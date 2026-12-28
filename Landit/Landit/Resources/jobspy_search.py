#!/usr/bin/env python3
"""
Landit JobSpy runner — takes JSON on stdin, prints JSON results to stdout.
Called by Landit via Process. No server needed.

Usage:
    echo '{"query":"software engineer","location":"San Francisco"}' | python3 jobspy_search.py

Requires: pip3 install python-jobspy==1.1.82   (the version this runner is verified against)

Reliability strategy:
- Each site is scraped INDEPENDENTLY in its own try/except.
- A single site failure NEVER zeros out other sites' results.
- Per-site counts and errors are returned so the Swift caller can surface them.
"""

import json
import sys
import math
from concurrent.futures import ThreadPoolExecutor, as_completed


def scrub(obj):
    """Replace NaN/Infinity with None — JSONSerialization rejects them."""
    if isinstance(obj, float) and (math.isnan(obj) or math.isinf(obj)):
        return None
    if isinstance(obj, dict):
        return {k: scrub(v) for k, v in obj.items()}
    if isinstance(obj, list):
        return [scrub(v) for v in obj]
    return obj


def scrape_site(scrape_jobs, site, query, location, distance, results_wanted, is_remote, country_indeed):
    """Scrape a single site. Returns (site, records, error_or_None)."""
    try:
        df = scrape_jobs(
            site_name=[site],
            search_term=query,
            location=location,
            distance=distance,
            results_wanted=results_wanted,
            is_remote=is_remote,
            country_indeed=country_indeed,
        )
        if df is None or len(df) == 0:
            return (site, [], None)
        records = df.where(df.notna(), None).to_dict(orient="records")
        # Tag every record with the site it came from so the Swift side can attribute it
        for r in records:
            r["_landit_site"] = site
        return (site, records, None)
    except Exception as e:
        return (site, [], f"{site}: {type(e).__name__}: {str(e)[:200]}")


def main():
    try:
        req = json.loads(sys.stdin.read())
    except json.JSONDecodeError:
        print(json.dumps({"error": "Invalid JSON input", "jobs": []}))
        sys.exit(1)

    try:
        from jobspy import scrape_jobs
    except ImportError:
        print(json.dumps({"error": "python-jobspy not installed. Run: pip3 install python-jobspy", "jobs": []}))
        sys.exit(1)

    query = req.get("query", "")
    location = req.get("location", "")
    # Default to only sites that actually work upstream. ZipRecruiter and
    # Google are Cloudflare-walled (HTTP 403 cf-waf), Glassdoor returns
    # HTTP 400 — all three silently return 0 jobs in python-jobspy 1.1.82.
    # See speedyapply/JobSpy#302.
    sites = req.get("sites", ["indeed", "linkedin"])
    results_wanted = req.get("results_wanted", 50)
    distance = req.get("distance", 50)
    is_remote = req.get("is_remote", False)
    country_indeed = req.get("country_indeed", "USA")

    all_records = []
    errors = []
    per_site_counts = {}

    # Scrape each site in parallel — one site's failure cannot affect another.
    with ThreadPoolExecutor(max_workers=len(sites)) as pool:
        futures = {
            pool.submit(
                scrape_site,
                scrape_jobs, site, query, location,
                distance, results_wanted, is_remote, country_indeed
            ): site
            for site in sites
        }
        for fut in as_completed(futures):
            try:
                site, records, err = fut.result(timeout=90)
                per_site_counts[site] = len(records)
                if err:
                    errors.append(err)
                if records:
                    all_records.extend(records)
            except Exception as e:
                site = futures[fut]
                errors.append(f"{site}: future failed: {str(e)[:200]}")
                per_site_counts[site] = 0

    all_records = scrub(all_records)

    result = {
        "jobs": all_records,
        "count": len(all_records),
        "per_site_counts": per_site_counts,
    }
    if errors:
        result["warnings"] = errors

    print(json.dumps(result, default=str))


if __name__ == "__main__":
    main()
