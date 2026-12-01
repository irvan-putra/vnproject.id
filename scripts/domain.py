import json, ssl, socket, sys, urllib.request, datetime
from zoneinfo import ZoneInfo

import os
OUT = "data/domain.json"
WIB = ZoneInfo("Asia/Jakarta")
DOMAIN = 'vnproject.id'
KNOWN = None
UA = 'vnproject.id-watch'


def write(data):
    os.makedirs("data", exist_ok=True)
    with open(OUT, "w") as f:
        json.dump(data, f, indent=2)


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


def main():
    now = datetime.datetime.now(WIB)
    d = {"domain": DOMAIN, "status": "ok"}
    if KNOWN:
        d["note"] = KNOWN
    try:
        d.update(tls_info(DOMAIN))
    except ssl.SSLCertVerificationError:
        d["https"] = True
        d["tls_error"] = "certificate verification failed"
        d["status"] = "failed"
    except Exception as e:
        d["https"] = False
        d["tls_error"] = type(e).__name__
        d["status"] = "failed"
    try:
        exp = rdap_expiry(DOMAIN)
        if exp:
            d["domain_expires"] = exp
            d["domain_days_left"] = (datetime.date.fromisoformat(exp) - now.date()).days
    except Exception as e:
        d["rdap_error"] = type(e).__name__
        if d["status"] == "ok":
            d["status"] = "failed"
    if d.get("cert_days_left") is not None and d["cert_days_left"] < 30 and d["status"] == "ok":
        d["status"] = "attention"
    if d.get("domain_days_left") is not None and d["domain_days_left"] < 45 and d["status"] == "ok":
        d["status"] = "attention"
    if d["status"] == "failed" and KNOWN:
        d["known"] = True
    data = {"check": "domain", "ran_at": now.isoformat(timespec="seconds"),
            "status": "attention" if (d["status"] == "failed" and KNOWN) else d["status"],
            "domain": d, "expected_interval_hours": 168,
            "note": "TLS days-left and RDAP expiry, all public data. Registrar auto-renew state is not visible."}
    write(data)
    sys.exit(1 if (d["status"] == "failed" and not KNOWN) else 0)


if __name__ == "__main__":
    main()
