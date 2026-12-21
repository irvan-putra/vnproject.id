"""vnproject.id watch: TLS certificate days-left and registration (RDAP) expiry.

Moved into this repo on 2026-12-01 at Irvan's ask: each domain-owning repo
watches its own domain. Cadence set 2026-12-11 from his review choice
(6, active domains): the certificate is still checked weekly and the RDAP expiry
lookup moved to once a month.

Exit code 1 means an unexpected failure (a TLS or read error we did not
expect); a known state reports attention without failing. Report-only.
"""
import argparse
import datetime
import json
import os
import socket
import ssl
import sys
import urllib.request
from zoneinfo import ZoneInfo

OUT = "data/domain.json"
WIB = ZoneInfo("Asia/Jakarta")
DOMAIN = 'vnproject.id'
KNOWN = None
UA = 'vnproject.id-watch'
# How often the scheduled run repeats: weekly for the certificate, monthly for the expiry.
INTERVAL_HOURS = 168
NOTE = ("TLS days-left and RDAP expiry, all public data. Registrar auto-renew state is not visible.")


def write(data):
    os.makedirs("data", exist_ok=True)
    with open(OUT, "w") as f:
        json.dump(data, f, indent=2)


def load_previous():
    """The last committed result, so a partial run never blanks the other half."""
    try:
        with open(OUT) as f:
            prev = json.load(f)
        return prev if isinstance(prev, dict) else {}
    except Exception:
        return {}


def tls_info(domain):
    ctx = ssl.create_default_context()
    with socket.create_connection((domain, 443), timeout=15) as sock:
        with ctx.wrap_socket(sock, server_hostname=domain) as s:
            cert = s.getpeercert()
    exp = datetime.datetime.strptime(cert["notAfter"], "%b %d %H:%M:%S %Y %Z").replace(tzinfo=datetime.timezone.utc)
    days = (exp - datetime.datetime.now(datetime.timezone.utc)).days
    return {"https": True, "cert_expires": exp.date().isoformat(), "cert_days_left": days}


def rdap_expiry(domain):
    req = urllib.request.Request("https://rdap.org/domain/" + domain,
                                 headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=30) as r:
        data = json.load(r)
    for ev in data.get("events", []):
        if ev.get("eventAction") == "expiration" and ev.get("eventDate"):
            return ev["eventDate"][:10]
    return None


def days_left(iso_date, today):
    """Recomputed every run, so a carried-over date still reports today's count."""
    if not iso_date:
        return None
    try:
        return (datetime.date.fromisoformat(iso_date) - today).days
    except ValueError:
        return None


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    g = ap.add_mutually_exclusive_group()
    g.add_argument("--tls-only", action="store_true",
                   help="check the certificate only (the weekly scheduled run)")
    g.add_argument("--expiry-only", action="store_true",
                   help="read the RDAP expiry only (the monthly scheduled run)")
    args = ap.parse_args()

    now = datetime.datetime.now(WIB)
    prev = load_previous().get("domain") or {}
    d = {"domain": DOMAIN}
    if KNOWN:
        d["note"] = KNOWN
    status = "ok"

    if not args.expiry_only:
        try:
            d.update(tls_info(DOMAIN))
        except ssl.SSLCertVerificationError:
            d["https"] = True
            d["tls_error"] = "certificate verification failed"
            status = "failed"
        except Exception as e:
            d["https"] = False
            d["tls_error"] = type(e).__name__
            status = "failed"
        d["tls_checked_at"] = now.isoformat(timespec="seconds")
    else:
        # Not probed this run: keep the last observed certificate state, with
        # its own checked-at so the age of that observation stays visible.
        for k in ("https", "cert_expires", "tls_error", "tls_checked_at"):
            if k in prev:
                d[k] = prev[k]
        carried = days_left(prev.get("cert_expires"), now.date())
        if carried is not None:
            d["cert_days_left"] = carried

    if not args.tls_only:
        try:
            exp = rdap_expiry(DOMAIN)
            if exp:
                d["domain_expires"] = exp
                d["expiry_checked_at"] = now.isoformat(timespec="seconds")
        except Exception as e:
            d["rdap_error"] = type(e).__name__
            if status == "ok":
                status = "failed"
    else:
        if prev.get("domain_expires"):
            d["domain_expires"] = prev["domain_expires"]
        if prev.get("expiry_checked_at"):
            d["expiry_checked_at"] = prev["expiry_checked_at"]
        d["domain_days_left"] = days_left(d.get("domain_expires"), now.date())

    if d.get("domain_days_left") is None and d.get("domain_expires"):
        d["domain_days_left"] = days_left(d["domain_expires"], now.date())

    if d.get("cert_days_left") is not None and d["cert_days_left"] < 30 and status == "ok":
        status = "attention"
    if d.get("domain_days_left") is not None and d["domain_days_left"] < 45 and status == "ok":
        status = "attention"
    if d.get("tls_error") and KNOWN and status == "ok":
        # A carried-over known TLS problem still flags the domain, even on a run
        # that only read the expiry.
        status = "attention"
    d["status"] = status
    if status == "failed" and KNOWN:
        d["known"] = True

    mode = "expiry" if args.expiry_only else "tls" if args.tls_only else "full"
    write({"check": "domain", "ran_at": now.isoformat(timespec="seconds"), "mode": mode,
           "status": "attention" if (status == "failed" and KNOWN) else status,
           "domain": d, "expected_interval_hours": INTERVAL_HOURS, "note": NOTE})
    sys.exit(1 if (status == "failed" and not KNOWN) else 0)


if __name__ == "__main__":
    main()
