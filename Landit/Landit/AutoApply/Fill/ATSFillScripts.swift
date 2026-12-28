import Foundation

/// JavaScript payloads that fill common form fields on each supported ATS.
///
/// Each script is a single function that takes a JSON object of answers and
/// walks the page, filling inputs by name, label, or placeholder. The script
/// is injected into the WKWebView after the page's `didFinish` load event.
///
/// Design notes:
///
/// - **No autosubmit.** The human clicks Submit. The fill script's job is to
///   eliminate typing, not to click the "Submit Application" button. That
///   keeps us out of any "your bot applied to 500 jobs" failure mode.
///
/// - **Fill-if-empty only.** If a field already has a value (user pasted
///   something before clicking "Assist"), we don't overwrite it.
///
/// - **Dispatch input events.** React-based forms (Lever, Ashby) need an
///   `input` or `change` event after programmatic value-set to trigger their
///   state updates, otherwise the field looks filled but the form state is
///   empty and Submit rejects it. We fire both for safety.
///
/// - **Label-based matching.** We match by `label` text when possible because
///   input `name` attributes are randomly generated on most modern ATSes.
enum ATSFillScripts {
    /// Return the JS payload appropriate for a given ATS. The answers are
    /// embedded directly into the script as a JSON literal — we don't use
    /// `evaluateJavaScript(...)`'s argument passing because it serializes to
    /// JS types in ways that confuse some ATS frameworks.
    static func script(for ats: ATSKind, answersJSON: String) -> String? {
        let common = commonHelpers
        switch ats {
        case .greenhouse:
            return "\(common)\n\(greenhouseFill(answersJSON: answersJSON))"
        case .lever:
            return "\(common)\n\(leverFill(answersJSON: answersJSON))"
        case .ashby:
            return "\(common)\n\(ashbyFill(answersJSON: answersJSON))"
        default:
            return nil
        }
    }

    // MARK: - Shared helpers injected before every fill script

    /// A small JS utility library that all ATS fill scripts assume is in
    /// scope. Keeps each ATS script short and readable.
    private static let commonHelpers = """
    (function() {
      if (window.__landitHelpers) return;
      window.__landitHelpers = true;

      // Fire input + change events so React/Vue state machines pick up the change.
      window.__landitSetValue = function(el, value, fieldName) {
        const skipped = (reason) => {
          if (fieldName) window.__landitSkippedFields.push(fieldName + ':' + reason);
          return false;
        };
        if (!el || value == null || value === '') return skipped('missing');
        if (el.value && el.value.trim() !== '') return skipped('already_filled'); // don't overwrite
        if (el.tagName === 'SELECT') {
          const wanted = String(value).trim().toLowerCase();
          const option = Array.from(el.options).find(o =>
            String(o.value).trim().toLowerCase() === wanted ||
            String(o.textContent || '').trim().toLowerCase() === wanted
          );
          if (!option) return skipped('option_not_found');
          el.value = option.value;
          el.dispatchEvent(new Event('input',  { bubbles: true }));
          el.dispatchEvent(new Event('change', { bubbles: true }));
          if (fieldName) window.__landitFilledFields.push(fieldName);
          return true;
        }
        const prototype = el.tagName === 'TEXTAREA'
          ? HTMLTextAreaElement.prototype
          : HTMLInputElement.prototype;
        const descriptor = Object.getOwnPropertyDescriptor(prototype, 'value');
        if (!descriptor || !descriptor.set) return skipped('unsupported');
        const setter = descriptor.set;
        setter.call(el, String(value));
        el.dispatchEvent(new Event('input',  { bubbles: true }));
        el.dispatchEvent(new Event('change', { bubbles: true }));
        if (fieldName) window.__landitFilledFields.push(fieldName);
        return true;
      };

      // Find an input whose associated <label> text matches the given regex.
      window.__landitFindByLabel = function(regex) {
        const labels = Array.from(document.querySelectorAll('label'));
        for (const label of labels) {
          if (!regex.test(label.textContent || '')) continue;
          // 1) label[for]
          const id = label.getAttribute('for');
          if (id) {
            const el = document.getElementById(id);
            if (el) return el;
          }
          // 2) input nested inside label
          const nested = label.querySelector('input, textarea, select');
          if (nested) return nested;
        }
        return null;
      };

      // Find an input by any combination of name / id / placeholder attribute.
      window.__landitFindByAttr = function(regex) {
        const inputs = Array.from(document.querySelectorAll('input, textarea, select'));
        return inputs.find(el => {
          const hay = [el.name, el.id, el.placeholder, el.getAttribute('aria-label')]
            .filter(Boolean).join(' ');
          return regex.test(hay);
        }) || null;
      };

      // Set a radio group's selected option by value regex.
      window.__landitSelectRadio = function(groupName, valueRegex, fieldName) {
        const radios = document.querySelectorAll(
          `input[type=radio][name="${groupName}"]`
        );
        for (const r of radios) {
          if (valueRegex.test(r.value) || valueRegex.test(r.labels?.[0]?.textContent || '')) {
            r.checked = true;
            r.dispatchEvent(new Event('change', { bubbles: true }));
            if (fieldName) window.__landitFilledFields.push(fieldName);
            return true;
          }
        }
        if (fieldName) window.__landitSkippedFields.push(fieldName + ':option_not_found');
        return false;
      };

      // Generic "find by label text, then by attr" fallback.
      window.__landitFind = function(labelRegex, attrRegex) {
        return window.__landitFindByLabel(labelRegex)
            || window.__landitFindByAttr(attrRegex);
      };

      // Report the fill result back to the host Swift process via the
      // messageHandler named "landitFillResult". The host shows a toast.
      window.__landitReport = function(result) {
        try {
          result.filled_fields = window.__landitFilledFields || [];
          result.skipped_fields = window.__landitSkippedFields || [];
          window.webkit.messageHandlers.landitFillResult.postMessage(result);
        } catch (e) { /* no handler in dev / non-WKWebView contexts */ }
      };
    })();
    """

    // MARK: - Greenhouse
    //
    // Greenhouse form anatomy (as of 2026):
    //  - Form lives at boards.greenhouse.io/<company>/jobs/<id>
    //  - First name: input#first_name
    //  - Last name:  input#last_name
    //  - Email:      input#email
    //  - Phone:      input#phone
    //  - Resume:     input#resume (file)
    //  - Cover:      input#cover_letter (file) or textarea#cover_letter_text
    //  - LinkedIn:   custom question, label starts with "LinkedIn"
    //  - Work auth:  "Are you legally authorized..." radio group
    //  - Sponsorship:"Will you now or in the future require sponsorship..." radio
    //
    // Company-hosted pages that iframe Greenhouse are intentionally left
    // manual until frame-origin handling can be audited independently.
    private static func greenhouseFill(answersJSON: String) -> String {
        return """
        (function() {
          const a = \(answersJSON);
          let filled = 0;
          window.__landitFilledFields = [];
          window.__landitSkippedFields = [];

          const byId = (id) => document.getElementById(id);

          if (a.firstName) filled += __landitSetValue(byId('first_name'),  a.firstName, 'first_name') ? 1 : 0;
          if (a.lastName)  filled += __landitSetValue(byId('last_name'),   a.lastName, 'last_name')  ? 1 : 0;
          if (a.email)     filled += __landitSetValue(byId('email'),       a.email, 'email')     ? 1 : 0;
          if (a.phone)     filled += __landitSetValue(byId('phone'),       a.phone, 'phone')     ? 1 : 0;

          // LinkedIn custom question — label starts with "LinkedIn"
          if (a.linkedinUrl) {
            const el = __landitFind(/linkedin/i, /linkedin/i);
            filled += __landitSetValue(el, a.linkedinUrl, 'linkedin') ? 1 : 0;
          }
          // GitHub
          if (a.githubUrl) {
            const el = __landitFind(/github/i, /github/i);
            filled += __landitSetValue(el, a.githubUrl, 'github') ? 1 : 0;
          }
          // Portfolio / website
          if (a.portfolioUrl) {
            const el = __landitFind(/website|portfolio/i, /website|portfolio/i);
            filled += __landitSetValue(el, a.portfolioUrl, 'portfolio') ? 1 : 0;
          }

          // Work authorization radios
          if (a.authorizedToWork) {
            const authInput = __landitFindByLabel(/legally authorized to work/i);
            if (authInput && authInput.name) {
              filled += __landitSelectRadio(authInput.name, new RegExp(a.authorizedToWork, 'i'), 'authorized_to_work') ? 1 : 0;
            }
          }
          if (a.requireSponsorship) {
            const spInput = __landitFindByLabel(/require sponsorship|visa sponsorship/i);
            if (spInput && spInput.name) {
              filled += __landitSelectRadio(spInput.name, new RegExp(a.requireSponsorship, 'i'), 'require_sponsorship') ? 1 : 0;
            }
          }

          __landitReport({ ats: 'greenhouse', filled: filled });
        })();
        """
    }

    // MARK: - Lever
    //
    // Lever form anatomy:
    //  - URL pattern: jobs.lever.co/<company>/<posting-id>/apply
    //  - Name:       input[name="name"]   (single full-name field)
    //  - Email:      input[name="email"]
    //  - Phone:      input[name="phone"]
    //  - Resume:     input[name="resume"] (file)
    //  - Cover:      textarea[name="comments"]
    //  - LinkedIn:   input[name="urls[LinkedIn]"]
    //  - GitHub:     input[name="urls[GitHub]"]
    //  - Portfolio:  input[name="urls[Portfolio]"]
    //  - "How did you hear about us": select[name="referral"]
    private static func leverFill(answersJSON: String) -> String {
        return """
        (function() {
          const a = \(answersJSON);
          let filled = 0;
          window.__landitFilledFields = [];
          window.__landitSkippedFields = [];
          const byName = (n) => document.querySelector(`[name="${n}"]`);

          // Lever uses one "full name" field
          if (a.firstName || a.lastName) {
            const full = [a.firstName, a.lastName].filter(Boolean).join(' ');
            filled += __landitSetValue(byName('name'), full, 'name') ? 1 : 0;
          }
          if (a.email) filled += __landitSetValue(byName('email'), a.email, 'email') ? 1 : 0;
          if (a.phone) filled += __landitSetValue(byName('phone'), a.phone, 'phone') ? 1 : 0;

          if (a.linkedinUrl)  filled += __landitSetValue(byName('urls[LinkedIn]'),  a.linkedinUrl, 'linkedin')  ? 1 : 0;
          if (a.githubUrl)    filled += __landitSetValue(byName('urls[GitHub]'),    a.githubUrl, 'github')    ? 1 : 0;
          if (a.portfolioUrl) filled += __landitSetValue(byName('urls[Portfolio]'), a.portfolioUrl, 'portfolio') ? 1 : 0;
          if (a.otherUrl)     filled += __landitSetValue(byName('urls[Other]'),     a.otherUrl, 'other_url')     ? 1 : 0;

          // "How did you hear about us" — Lever renders as a <select> OR an
          // input[name=referral]. Handle both.
          if (a.referralSource) {
            const sel = byName('referral');
            filled += __landitSetValue(sel, a.referralSource, 'referral_source') ? 1 : 0;
          }

          __landitReport({ ats: 'lever', filled: filled });
        })();
        """
    }

    // MARK: - Ashby
    //
    // Ashby form anatomy (jobs.ashbyhq.com/<company>/<job-id>):
    //  - Rendered by React, inputs have dynamic IDs — match by label text.
    //  - Labels are wrapped in <label class="ashby-...">. Always matches
    //    reliably via __landitFindByLabel.
    //  - "Full Name" — single field
    //  - "Email"
    //  - "Phone"
    //  - "LinkedIn", "GitHub", "Website" custom questions
    private static func ashbyFill(answersJSON: String) -> String {
        return """
        (function() {
          const a = \(answersJSON);
          let filled = 0;
          window.__landitFilledFields = [];
          window.__landitSkippedFields = [];

          if (a.firstName || a.lastName) {
            const full = [a.firstName, a.lastName].filter(Boolean).join(' ');
            const el = __landitFind(/full name|^name$/i, /full.?name|^name$/i);
            filled += __landitSetValue(el, full, 'name') ? 1 : 0;
          }
          if (a.email) {
            const el = __landitFind(/email/i, /email/i);
            filled += __landitSetValue(el, a.email, 'email') ? 1 : 0;
          }
          if (a.phone) {
            const el = __landitFind(/phone/i, /phone|mobile/i);
            filled += __landitSetValue(el, a.phone, 'phone') ? 1 : 0;
          }
          if (a.linkedinUrl) {
            const el = __landitFind(/linkedin/i, /linkedin/i);
            filled += __landitSetValue(el, a.linkedinUrl, 'linkedin') ? 1 : 0;
          }
          if (a.githubUrl) {
            const el = __landitFind(/github/i, /github/i);
            filled += __landitSetValue(el, a.githubUrl, 'github') ? 1 : 0;
          }
          if (a.portfolioUrl) {
            const el = __landitFind(/website|portfolio/i, /website|portfolio/i);
            filled += __landitSetValue(el, a.portfolioUrl, 'portfolio') ? 1 : 0;
          }

          __landitReport({ ats: 'ashby', filled: filled });
        })();
        """
    }

}
