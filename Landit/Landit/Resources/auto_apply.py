#!/usr/bin/env python3
"""
Landit Auto-Apply — Playwright-based form filler for Greenhouse, Lever, and Ashby.

Called by Landit via Process(). Reads JSON on stdin, fills the application
form in a headed browser, and prints JSON result to stdout.

Input JSON:
{
    "url": "https://boards.greenhouse.io/acme/jobs/12345",
    "ats": "greenhouse",
    "answers": { ... ApplicationAnswers fields ... },
    "company": "Acme Inc",
    "role": "Software Engineer",
    "headless": false,
    "timeout_ms": 60000
}

Output JSON:
{
    "status": "filled",       // "filled", "submitted", "error"
    "filled_count": 8,
    "filled_fields": ["first_name", "email"],
    "skipped_fields": ["cover_letter"],
    "submitted": false,
    "error": null
}

Supported ATS: greenhouse, lever, ashby.
Does NOT click Submit — leaves the form filled for human review.

Requires: pip install playwright && python -m playwright install chromium
"""

import json
import re
import sys
from urllib.parse import urlparse


ALLOWED_ATS_DOMAINS = {
    "greenhouse": ("greenhouse.io",),
    "lever": ("lever.co",),
    "ashby": ("ashbyhq.com", "ashby.hq"),
}


def host_matches(host, domain):
    return host == domain or host.endswith("." + domain)


def validate_application_url(url, ats):
    parsed = urlparse(url)
    if parsed.scheme.lower() != "https" or not parsed.hostname:
        return False
    return any(
        host_matches(parsed.hostname.lower(), domain)
        for domain in ALLOWED_ATS_DOMAINS.get(ats, ())
    )


def fill_greenhouse(page, answers, company, role):
    """Fill a Greenhouse application form."""
    filled = 0
    skipped = []
    filled_fields = []

    def safe_fill(selector, value, field_name):
        nonlocal filled
        if not value:
            skipped.append(field_name)
            return
        try:
            el = page.query_selector(selector)
            if el and el.is_visible():
                if el.input_value().strip():
                    skipped.append(f"{field_name}:already_filled")
                    return
                el.fill(str(value))
                filled += 1
                filled_fields.append(field_name)
            else:
                skipped.append(field_name)
        except Exception:
            skipped.append(field_name)

    def safe_click_radio(question_pattern, value_text, field_name):
        """Click a radio/checkbox by its label text near a fieldset."""
        nonlocal filled
        if not value_text:
            return
        try:
            containers = page.query_selector_all("fieldset, .field, [role='group']")
            for container in containers:
                question = (container.inner_text() or "").strip()
                if not re.search(question_pattern, question, re.IGNORECASE):
                    continue
                for label in container.query_selector_all("label"):
                    text = (label.inner_text() or "").strip().lower()
                    if value_text.lower() in text:
                        label.click()
                        filled += 1
                        filled_fields.append(field_name)
                        return
            skipped.append(field_name)
        except Exception:
            skipped.append(field_name)

    # Wait for the form to render (React hydration)
    page.wait_for_selector("#application_form, form[data-controller]", timeout=10000)
    page.wait_for_timeout(1000)

    # Identity fields — Greenhouse uses id-based selectors
    safe_fill("#first_name", answers.get("firstName"), "first_name")
    safe_fill("#last_name", answers.get("lastName"), "last_name")
    safe_fill("#email", answers.get("email"), "email")
    safe_fill("#phone", answers.get("phone"), "phone")

    # Location
    safe_fill("#job_application_location", answers.get("city"), "location")

    # Links — Greenhouse labels these generically, find by label text
    link_fields = page.query_selector_all(".field")
    for field in link_fields:
        try:
            label_el = field.query_selector("label")
            if not label_el:
                continue
            label_text = (label_el.inner_text() or "").lower()
            input_el = field.query_selector("input[type='text'], input[type='url']")
            if not input_el:
                continue
            if input_el.input_value().strip():
                continue

            if "linkedin" in label_text and answers.get("linkedinUrl"):
                input_el.fill(answers["linkedinUrl"])
                filled += 1
                filled_fields.append("linkedin")
            elif "github" in label_text and answers.get("githubUrl"):
                input_el.fill(answers["githubUrl"])
                filled += 1
                filled_fields.append("github")
            elif "portfolio" in label_text or "website" in label_text:
                if answers.get("portfolioUrl"):
                    input_el.fill(answers["portfolioUrl"])
                    filled += 1
                    filled_fields.append("portfolio")
        except Exception:
            continue

    # Work authorization radios
    if answers.get("authorizedToWork"):
        is_yes = answers["authorizedToWork"].lower() in ("yes", "true")
        safe_click_radio("authorized|legally authorized", "yes" if is_yes else "no", "authorized_to_work")

    if answers.get("requireSponsorship"):
        is_yes = answers["requireSponsorship"].lower() in ("yes", "true")
        safe_click_radio("sponsorship|visa", "yes" if is_yes else "no", "require_sponsorship")

    # Resume upload
    if answers.get("resumePath"):
        try:
            file_input = page.query_selector("input[type='file']")
            if file_input:
                file_input.set_input_files(answers["resumePath"])
                filled += 1
                filled_fields.append("resume")
            else:
                skipped.append("resume")
        except Exception:
            skipped.append("resume")

    # How did you hear about us
    if answers.get("referralSource"):
        safe_fill(
            "input[name*='how_did_you_hear'], input[name*='source'], #job_application_how_did_you_hear_about_this_job",
            answers["referralSource"],
            "referral_source"
        )

    return filled, skipped, filled_fields


def fill_lever(page, answers, company, role):
    """Fill a Lever application form."""
    filled = 0
    skipped = []
    filled_fields = []

    def safe_fill(selector, value, field_name):
        nonlocal filled
        if not value:
            skipped.append(field_name)
            return
        try:
            el = page.query_selector(selector)
            if el and el.is_visible():
                if el.input_value().strip():
                    skipped.append(f"{field_name}:already_filled")
                    return
                if el.evaluate("el => el.tagName") == "SELECT":
                    el.select_option(label=str(value))
                else:
                    el.fill(str(value))
                filled += 1
                filled_fields.append(field_name)
            else:
                skipped.append(field_name)
        except Exception:
            skipped.append(field_name)

    # Wait for form
    page.wait_for_selector(".application-form, .postings-btn-wrapper", timeout=10000)
    page.wait_for_timeout(1000)

    # Lever uses a single "name" field (full name)
    full_name = " ".join(filter(None, [answers.get("firstName"), answers.get("lastName")]))
    safe_fill("input[name='name']", full_name, "name")
    safe_fill("input[name='email']", answers.get("email"), "email")
    safe_fill("input[name='phone']", answers.get("phone"), "phone")
    safe_fill("input[name='org']", answers.get("currentCompany"), "current_company")

    # Lever URL fields — labeled as urls[LinkedIn], urls[GitHub], etc.
    safe_fill("input[name='urls[LinkedIn]']", answers.get("linkedinUrl"), "linkedin")
    safe_fill("input[name='urls[GitHub]']", answers.get("githubUrl"), "github")
    safe_fill("input[name='urls[Portfolio]']", answers.get("portfolioUrl"), "portfolio")
    safe_fill("input[name='urls[Twitter]']", answers.get("twitterUrl"), "twitter")
    safe_fill("input[name='urls[Other]']", answers.get("otherUrl"), "other_url")

    # Resume upload
    if answers.get("resumePath"):
        try:
            file_input = page.query_selector("input[type='file']")
            if file_input:
                file_input.set_input_files(answers["resumePath"])
                filled += 1
                filled_fields.append("resume")
            else:
                skipped.append("resume")
        except Exception:
            skipped.append("resume")

    # Additional info textarea (Lever has a freeform "Additional information" area)
    # We could put the "why this company" template here
    if answers.get("whyThisCompanyTemplate"):
        why = answers["whyThisCompanyTemplate"]
        why = why.replace("{company}", company).replace("{role}", role)
        try:
            textarea = page.query_selector("textarea[name='comments']")
            if textarea and textarea.is_visible():
                if textarea.input_value().strip():
                    skipped.append("why_this_company:already_filled")
                else:
                    textarea.fill(why)
                    filled += 1
                    filled_fields.append("why_this_company")
        except Exception:
            pass

    return filled, skipped, filled_fields


def fill_ashby(page, answers, company, role):
    """Fill stable, low-risk Ashby fields by their visible labels."""
    filled = 0
    skipped = []
    filled_fields = []

    def safe_fill_label(pattern, value, field_name):
        nonlocal filled
        if not value:
            skipped.append(field_name)
            return
        try:
            for label in page.query_selector_all("label"):
                text = (label.inner_text() or "").strip()
                if not re.search(pattern, text, re.IGNORECASE):
                    continue
                target_id = label.get_attribute("for")
                el = page.query_selector(f"#{target_id}") if target_id else label.query_selector("input, textarea")
                if not el or not el.is_visible():
                    continue
                if el.input_value().strip():
                    skipped.append(f"{field_name}:already_filled")
                    return
                el.fill(str(value))
                filled += 1
                filled_fields.append(field_name)
                return
            skipped.append(field_name)
        except Exception:
            skipped.append(field_name)

    page.wait_for_selector("input, textarea", timeout=10000)
    page.wait_for_timeout(500)
    full_name = " ".join(filter(None, [answers.get("firstName"), answers.get("lastName")]))
    safe_fill_label(r"full name|^name$", full_name, "name")
    safe_fill_label(r"email", answers.get("email"), "email")
    safe_fill_label(r"phone|mobile", answers.get("phone"), "phone")
    safe_fill_label(r"linkedin", answers.get("linkedinUrl"), "linkedin")
    safe_fill_label(r"github", answers.get("githubUrl"), "github")
    safe_fill_label(r"website|portfolio", answers.get("portfolioUrl"), "portfolio")

    if answers.get("resumePath"):
        try:
            file_input = page.query_selector("input[type='file']")
            if file_input:
                file_input.set_input_files(answers["resumePath"])
                filled += 1
                filled_fields.append("resume")
            else:
                skipped.append("resume")
        except Exception:
            skipped.append("resume")

    return filled, skipped, filled_fields


def main():
    raw = sys.stdin.read()
    try:
        request = json.loads(raw)
    except json.JSONDecodeError as e:
        print(json.dumps({"status": "error", "filled_count": 0, "filled_fields": [], "skipped_fields": [], "submitted": False, "error": f"Invalid JSON input: {e}"}))
        return

    url = request.get("url", "")
    ats = request.get("ats", "unknown")
    answers = request.get("answers", {})
    company = request.get("company", "")
    role = request.get("role", "")
    headless = request.get("headless", False)
    timeout_ms = request.get("timeout_ms", 60000)

    if ats not in ("greenhouse", "lever", "ashby"):
        print(json.dumps({
            "status": "error",
            "filled_count": 0,
            "filled_fields": [],
            "skipped_fields": [],
            "submitted": False,
            "error": f"Unsupported ATS: {ats}. Only greenhouse, lever, and ashby are supported."
        }))
        return

    if not validate_application_url(url, ats):
        print(json.dumps({
            "status": "error",
            "filled_count": 0,
            "filled_fields": [],
            "skipped_fields": [],
            "submitted": False,
            "error": "Application URL must be HTTPS and belong to the selected ATS."
        }))
        return

    # Headless execution is intentionally prohibited. The supported flow is a
    # visible browser that the user can inspect before deciding what to do.
    if headless:
        print(json.dumps({
            "status": "error",
            "filled_count": 0,
            "filled_fields": [],
            "skipped_fields": [],
            "submitted": False,
            "error": "Headless application execution is disabled; review requires a visible browser."
        }))
        return

    try:
        from playwright.sync_api import sync_playwright
    except ImportError:
        print(json.dumps({
            "status": "error",
            "filled_count": 0,
            "filled_fields": [],
            "skipped_fields": [],
            "submitted": False,
            "error": "playwright not installed. Run: pip install playwright && python -m playwright install chromium"
        }))
        return

    try:
        with sync_playwright() as p:
            browser = p.chromium.launch(headless=False)
            context = browser.new_context(
                viewport={"width": 1280, "height": 900},
            )
            page = context.new_page()
            page.set_default_timeout(timeout_ms)
            submission_detected = False

            def on_frame_navigated(frame):
                nonlocal submission_detected
                if frame != page.main_frame:
                    return
                lower_url = frame.url.lower()
                if any(marker in lower_url for marker in ("/thank", "/confirmation", "/submitted", "/success")):
                    submission_detected = True

            page.on("framenavigated", on_frame_navigated)
            page.goto(url, wait_until="networkidle")

            if ats == "greenhouse":
                filled, skipped, filled_fields = fill_greenhouse(page, answers, company, role)
            elif ats == "lever":
                filled, skipped, filled_fields = fill_lever(page, answers, company, role)
            else:
                filled, skipped, filled_fields = fill_ashby(page, answers, company, role)

            # Leave browser open for human review (headless=false).
            # The Swift side will wait for the process to exit — the user
            # closes the browser window when done reviewing.
            if not headless:
                try:
                    # Wait until browser is closed by user
                    page.wait_for_event("close", timeout=0)
                except Exception:
                    pass

            result = {
                "status": "submitted" if submission_detected else "filled",
                "filled_count": filled,
                "filled_fields": filled_fields,
                "skipped_fields": skipped,
                "submitted": submission_detected,
                "observed_url": page.url,
                "error": None
            }
            browser.close()

    except Exception as e:
        result = {
            "status": "error",
            "filled_count": 0,
            "filled_fields": [],
            "skipped_fields": [],
            "submitted": False,
            "error": f"{type(e).__name__}: {str(e)}"
        }

    print(json.dumps(result))


if __name__ == "__main__":
    main()
