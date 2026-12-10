#!/usr/bin/env python3
"""window-lease.py — refuse a measurement window when the bench is in use.

PURPOSE: the APU service on [strix-host] is shared with other machines, so any
measurement window can be contaminated by an established connection someone
else holds (docs/50 row 23). This script is the lease: a read-only probe of the
:8402 listen port (or any --port) on a bench, plus an optional --hold mode that
writes a lease record so two drivers cannot overlap the same box.

It answers one question — "is this bench free for a window?" — with a verdict,
a named reason, and an exit code, so a driver that refuses must not run.

Verdict FREE (exit 0): no foreign peer, and no live lease record. If a lease
record is present but expired, the verdict is FREE with a `WARN: stale lease`
line (the stale record is reported, never silently honored).

Verdict LEASED (exit 3): at least one established connection to --port has a
peer that is not the caller (not a --self-ip, default loopback), or a lease
record exists whose end is in the future. The named peers / lease owner are
printed.

Exit 4 — named error (fail closed): the probe could not run, the probe output
could not be parsed, the lease record could not be read or written, or a
required --hold input is missing. Any exit 3 or 4 means do not start the
window.

--hold MODE (acquire + refuse): --owner and --deck-sha are required (sha of
the deck the window would serve). The lease record is written to
--lease-dir/<host>-<port>.json with {schema, host, port, owner, deck_sha,
start, end}. --ttl-minutes sets the record's end (default 180). A live lease
held by a different owner, or a foreign peer, refuses with exit 3; a stale
record is replaced with a `WARN: stale lease` line; the same owner re-acquires
with a `WARN: same-owner refresh` line.

The probe is read-only: it runs `ss` on the bench and writes nothing there.
The only write anywhere is the lease record under --lease-dir, which is local
to the caller.

--local runs `ss` on the caller's own machine instead of ssh-ing to the bench
(for drivers that already run on the bench). The host is still recorded in the
lease record and the lease-dir key.

USAGE
-----
    window-lease.py --host H --port P [--self-ip A]... [--lease-dir D] [--json]
    window-lease.py --host H --port P --hold --owner O --deck-sha HEX
                    [--ttl-minutes N] [--lease-dir D] [--json]
    window-lease.py --selftest                        # hermetic: no ssh, no card

Hermetic inputs (used by --selftest and by offline development):
    --probe-file FILE   read ss output from FILE instead of running ssh
    --lease-dir DIR     where the lease record lives (default ~/.window-lease)

EXIT CODES  0 FREE/acquired · 3 LEASED (named) · 4 ERROR (named, fail closed)
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Optional, Sequence, Tuple

SCHEMA = "window-lease/1"
DEFAULT_TTL_MINUTES = 180
SSH_TIMEOUT_S = 15
LOOPBACK_IPS = {"127.0.0.1", "::1", "0.0.0.0"}

# --------------------------------------------------------------------------- helpers


class LeaseError(Exception):
    """A named refusal: probe failed, probe output unparseable, lease
    record unreadable. Carries the refusal code for the exit-4 line."""


class ParseError(LeaseError):
    """The ss output could not be parsed line by line (fail closed)."""


class ProbeError(LeaseError):
    """The probe could not run (ssh failed, missing binary)."""


def utc_now() -> datetime:
    """Current time in UTC; every timestamp comparison uses this."""
    return datetime.now(timezone.utc)


def iso(dt: datetime) -> str:
    """Serialize a datetime as an ISO-8601 UTC string for the record."""
    return dt.strftime("%Y-%m-%dT%H:%M:%SZ")


def parse_peer(token: str) -> Tuple[str, int]:
    """Parse one `Peer Address:Port` token into (ip, port).

    Handles both `1.2.3.4:5678` and bracketed IPv6 `[fe80::1]:8402`. Raises
    ParseError on anything else — an unparseable peer line must refuse the
    window, never be silently dropped.
    """
    token = token.strip()
    if token.startswith("["):
        close = token.find("]")
        if close == -1:
            raise ParseError("unbracketed IPv6 peer: %r" % token)
        ip = token[1:close]
        rest = token[close + 1:]
        if not rest.startswith(":"):
            raise ParseError("missing port after bracket: %r" % token)
        port_text = rest[1:]
    else:
        if ":" not in token:
            raise ParseError("peer has no :port: %r" % token)
        ip, port_text = token.rsplit(":", 1)
    if not port_text.isdigit():
        raise ParseError("peer port is not numeric: %r" % token)
    port = int(port_text)
    if not (0 <= port <= 65535):
        raise ParseError("peer port out of range: %r" % token)
    if not ip:
        raise ParseError("peer has no address: %r" % token)
    return ip, port


def parse_ss_output(text: str) -> list:
    """Parse `ss -tn state established` output into a list of (peer_ip, port).

    The header line starts with 'Recv-Q'; every non-blank line after it must be
    a row of at least 5 whitespace-separated fields. Anything malformed raises
    ParseError. Lines that are blank are ignored.
    """
    peers = []
    seen_header = False
    for lineno, raw in enumerate(text.splitlines(), 1):
        line = raw.strip()
        if not line:
            continue
        if not seen_header:
            if line.startswith("Recv-Q"):
                seen_header = True
                continue
            # Tolerate a bare peer list with no header (a hand-written probe
            # file): a single line matching the peer shape without a header is
            # accepted, but anything else is an error.
            tokens = line.split()
            if len(tokens) == 1:
                raise ParseError("line %d has no peer field: %r" % (lineno, raw))
            peers.append(parse_peer(tokens[-1]))
            continue
        tokens = line.split()
        if len(tokens) < 4:
            raise ParseError("line %d has %d fields, not >= 4: %r" % (lineno, len(tokens), raw))
        peers.append(parse_peer(tokens[-1]))
    return peers


def run_probe(host: str, port: int, self_ips: set, probe_file: Optional[str],
              local: bool = False) -> list:
    """Return the list of foreign peers for --port, or raise LeaseError.

    Read-only: ssh to the bench running ss, or (--local) run ss on the caller's
    own machine, or (--probe-file, for the selftest) read a file. Foreign means:
    not equal to a --self-ip, not loopback.
    """
    if probe_file is not None:
        try:
            text = Path(probe_file).read_text(encoding="utf-8")
        except OSError as exc:
            raise ProbeError("cannot read --probe-file: %s" % exc)
    elif local:
        cmd = ["ss", "-tn", "state", "established", "( sport = :%d )" % port]
        try:
            out = subprocess.run(cmd, capture_output=True, text=True,
                                 timeout=SSH_TIMEOUT_S + 10)
        except (OSError, subprocess.TimeoutExpired) as exc:
            raise ProbeError("probe could not run locally: %s" % exc)
        if out.returncode != 0:
            raise ProbeError("probe failed locally (rc %d): %s" % (out.returncode,
                                                                   out.stderr.strip()[:300]))
        text = out.stdout
    else:
        cmd = [
            "ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=%d" % SSH_TIMEOUT_S,
            host, "ss -tn state established '( sport = :%d )'" % port,
        ]
        try:
            out = subprocess.run(cmd, capture_output=True, text=True,
                                 timeout=SSH_TIMEOUT_S + 10)
        except (OSError, subprocess.TimeoutExpired) as exc:
            raise ProbeError("probe could not run on %s: %s" % (host, exc))
        if out.returncode != 0:
            raise ProbeError("probe failed on %s (rc %d): %s" % (host, out.returncode,
                                                                   out.stderr.strip()[:300]))
        text = out.stdout
    return _foreign_peers(parse_ss_output(text), self_ips)


def _foreign_peers(peers: list, self_ips: set) -> list:
    """Drop the caller's own peers, then de-duplicate while preserving order."""
    out = []
    seen = set()
    for ip, port in peers:
        if ip in self_ips or ip in LOOPBACK_IPS:
            continue
        if (ip, port) in seen:
            continue
        seen.add((ip, port))
        out.append((ip, port))
    return out


def lease_path(lease_dir: str, host: str, port: int) -> Path:
    """The lease record lives under --lease-dir keyed by host+port."""
    return Path(lease_dir) / ("%s-%d.json" % (host.replace(".", "_"), port))


def read_lease(path: Path) -> Tuple[Optional[dict], str]:
    """Read the lease record. Returns (record, status) with status in
    {"none", "active", "stale"}. A record that is present but unreadable is a
    LeaseError — a stale lease is reported, an unreadable one refuses the
    window.
    """
    if not path.exists():
        return None, "none"
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise LeaseError("lease record unreadable: %s" % exc)
    if not isinstance(raw, dict):
        raise LeaseError("lease record is not an object: %s" % path)
    end_text = raw.get("end")
    try:
        end = datetime.strptime(end_text, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
    except (TypeError, ValueError) as exc:
        raise LeaseError("lease record has no readable end: %s" % exc)
    if end > utc_now():
        return raw, "active"
    return raw, "stale"


def write_lease(path: Path, record: dict) -> None:
    """Write the lease record atomically (tmp + rename) so a crash never
    leaves half a record that a peer would read."""
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(
            mode="w", encoding="utf-8", prefix=".lease-", dir=str(path.parent),
            delete=False, suffix=".tmp",
        ) as fh:
            fh.write(json.dumps(record, indent=2, sort_keys=True) + "\n")
            tmp = fh.name
        os.replace(tmp, path)
    except OSError as exc:
        raise LeaseError("cannot write lease record: %s" % exc)


# --------------------------------------------------------------------------- verdict


def verdict_for(foreign_peers: list, lease: Optional[dict], lease_status: str) -> Tuple[str, str, list]:
    """Combine the probe and the lease record into (verdict, detail, warnings).

    verdict is "FREE" or "LEASED". detail is a one-line named reason. Warnings
    are `WARN: ...` strings — a stale lease never makes the verdict FREE
    silently, it makes it FREE-with-warning.
    """
    warnings = []
    reasons = []
    if lease is not None and lease_status == "active":
        reasons.append("live lease held by owner=%s (until %s, deck sha256 %s)" % (
            lease.get("owner"), lease.get("end"), lease.get("deck_sha") or "?"))
    elif lease is not None and lease_status == "stale":
        warnings.append("WARN: stale lease (owner=%s, ended %s) ignored" % (
            lease.get("owner"), lease.get("end")))
    if foreign_peers:
        names = ", ".join("%s:%d" % (ip, port) for ip, port in foreign_peers)
        reasons.append("foreign peers: %s" % names)
    if reasons:
        return "LEASED", "; ".join(reasons), warnings
    return "FREE", "no foreign peers and no live lease", warnings


def render(verdict: str, detail: str, warnings: list, peers: list,
           lease: Optional[dict], lease_status: str, owner_name: Optional[str] = None) -> str:
    """One readable block per verdict: the verdict line, the named reasons,
    then any WARN lines. The exit code carries the same fact."""
    lines = ["%s" % verdict]
    lines.append("  detail: %s" % detail)
    if peers:
        lines.append("  peers: %s" % ", ".join("%s:%d" % (ip, port) for ip, port in peers))
    if lease is not None:
        lines.append("  lease: %s owner=%s since=%s ends=%s deck=%s" % (
            lease_status, lease.get("owner"), lease.get("start"), lease.get("end"),
            lease.get("deck_sha") or "?"))
    if owner_name:
        lines.append("  hold: owner=%s" % owner_name)
    lines.extend("  %s" % w for w in warnings)
    return "\n".join(lines)


# --------------------------------------------------------------------------- hold


def do_hold(host: str, port: int, owner: str, deck_sha: str, ttl_minutes: int,
            lease_dir: str, probe_file: Optional[str], self_ips: set,
            local: bool = False) -> Tuple[int, str]:
    """Acquire the lease for a window, or refuse it (fail closed).

    Returns (exit_code, output). Refuses with 3 when a live lease is held by a
    different owner or a foreign peer is present; 4 on any infrastructure
    error. A stale record is replaced; the same owner re-acquires with a
    refresh warning.
    """
    if not deck_sha or not re.fullmatch(r"[0-9a-fA-F]{64}", deck_sha):
        raise LeaseError("--deck-sha must be 64 hex characters (the deck sha256)")
    peer_list = run_probe(host, port, self_ips, probe_file, local)
    lease_path_ = lease_path(lease_dir, host, port)
    lease, lease_status = read_lease(lease_path_)
    reasons = []
    warnings = []
    if lease_status == "active" and lease.get("owner") != owner:
        reasons.append("live lease held by owner=%s (until %s)" % (lease.get("owner"), lease.get("end")))
    elif lease_status == "stale":
        warnings.append("WARN: stale lease (owner=%s, ended %s) ignored" % (
            lease.get("owner"), lease.get("end")))
    elif lease_status == "active" and lease.get("owner") == owner:
        warnings.append("WARN: same-owner lease re-acquired, refreshed")
    if peer_list:
        names = ", ".join("%s:%d" % (ip, port) for ip, port in peer_list)
        reasons.append("foreign peers: %s" % names)
    if reasons:
        verdict = "LEASED"
        detail = "; ".join(reasons)
        return 3, render(verdict, detail, warnings, peer_list, lease, lease_status, owner)
    start = utc_now()
    record = {
        "schema": SCHEMA,
        "host": host,
        "port": port,
        "owner": owner,
        "deck_sha": deck_sha,
        "start": iso(start),
        "end": iso(start + timedelta(minutes=ttl_minutes)),
    }
    write_lease(lease_path_, record)
    detail = "lease acquired (ends %s, deck %s)" % (record["end"], deck_sha[:16])
    return 0, render("FREE", detail, warnings, peer_list, record, "active", owner)


# --------------------------------------------------------------------------- selftest


def _selftest_tmp() -> Path:
    """A hermetic temp dir under the repo's tmp/ for the selftest fixtures."""
    here = Path(__file__).resolve().parent.parent
    tmp_root = here / "tmp" / "lease-selftest"
    tmp_root.mkdir(parents=True, exist_ok=True)
    return Path(tempfile.mkdtemp(prefix="case-", dir=str(tmp_root)))


def _selftest_case(name, probe_text, lease_record, expected_verdict, expect_warn,
                   extra_args=(), owner="selftest-owner"):
    """Run window-lease.py as a subprocess against the fixtures and assert
    the verdict + WARN lines. Returns (ok, detail)."""
    tmp = _selftest_tmp()
    probe_file = tmp / "probe.txt"
    probe_file.write_text(probe_text, encoding="utf-8")
    lease_dir = tmp / "lease"
    lease_dir.mkdir()
    if lease_record is not None:
        path = lease_dir / "selftest_host-8402.json"
        path.write_text(json.dumps(lease_record), encoding="utf-8")
    args = [sys.executable, os.path.abspath(__file__), "--host", "selftest_host",
            "--port", "8402", "--lease-dir", str(lease_dir),
            "--probe-file", str(probe_file), *extra_args]
    try:
        out = subprocess.run(args, capture_output=True, text=True, timeout=60)
    except subprocess.TimeoutExpired as exc:
        return False, "subprocess timed out"
    text = (out.stdout or "") + (out.stderr or "")
    verdict_line = (out.stdout or "").strip().splitlines()[0] if (out.stdout or "").strip() else ""
    ok = True
    detail = []
    if expected_verdict == "FREE" and not text.startswith("FREE"):
        ok = False
        detail.append("expected FREE, got %r (rc=%d)" % (verdict_line, out.returncode))
    elif expected_verdict == "LEASED" and not text.startswith("LEASED"):
        ok = False
        detail.append("expected LEASED, got %r (rc=%d)" % (verdict_line, out.returncode))
    if expected_verdict == "FREE" and out.returncode != 0:
        ok = False
        detail.append("expected rc 0, got %d" % out.returncode)
    if expected_verdict == "LEASED" and out.returncode != 3:
        ok = False
        detail.append("expected rc 3, got %d" % out.returncode)
    for want in expect_warn:
        if want not in text:
            ok = False
            detail.append("expected %r in output, got: %s" % (want, text.strip()[:400]))
    return ok, "; ".join(detail) if detail else "rc=%d verdict=%s" % (out.returncode, verdict_line)


def run_selftest() -> int:
    """Hermetic negative-positive selftest: no ssh, no card, no bench.

    Three positive cases (no peer -> FREE; foreign peer -> LEASED named; stale
    lease -> FREE with a warning) plus a negative control: the parser is
    sabotaged in a copy, and the sabotaged copy's own selftest must fail.
    A gate that cannot fail is not a gate.
    """
    here = Path(__file__).resolve().parent.parent
    tmp_root = here / "tmp" / "lease-selftest"
    failures = []

    # --- case 1: no peer -> FREE
    case = _selftest_case(
        "FREE",
        "Recv-Q  Send-Q  Local Address:Port     Peer Address:Port\n",
        None, "FREE",
        expect_warn=(),
    )
    print("case 1 FREE (no peers): %s" % ("PASS" if case[0] else "FAIL"))
    if not case[0]:
        failures.append("FREE case: %s" % case[1])

    # --- case 2: foreign peer -> LEASED, named; caller and loopback excluded
    probe = (
        "Recv-Q  Send-Q  Local Address:Port     Peer Address:Port\n"
        "0      0      selftest_host:8402       192.168.6.148:36144\n"
        "0      0      selftest_host:8402       192.168.6.143:8402\n"
        "0      0      selftest_host:8402       127.0.0.1:8402\n"
    )
    case = _selftest_case(
        "LEASED",
        probe,
        None, "LEASED",
        expect_warn=(),
        extra_args=("--self-ip", "192.168.6.143"),
    )
    print("case 2 LEASED (foreign peer): %s" % ("PASS" if case[0] else "FAIL"))
    if not case[0]:
        failures.append("LEASED case: %s" % case[1])
    else:
        # additionally the foreign peer must be named and no excluded peer may
        # appear in the peers line
        tmp = _selftest_tmp()
        probe_file = tmp / "probe.txt"
        probe_file.write_text(probe, encoding="utf-8")
        lease_dir = tmp / "lease"
        lease_dir.mkdir()
        out = subprocess.run(
            [sys.executable, os.path.abspath(__file__), "--host", "selftest_host",
             "--port", "8402", "--lease-dir", str(lease_dir),
             "--probe-file", str(probe_file), "--self-ip", "192.168.6.143"],
            capture_output=True, text=True, timeout=60,
        )
        peers_line = out.stdout.split("peers:", 1)[-1] if "peers:" in out.stdout else ""
        if "192.168.6.148:36144" not in peers_line:
            failures.append("LEASED case: foreign peer not named in output: %s" % out.stdout)
        if "192.168.6.143" in peers_line or "127.0.0.1" in peers_line:
            failures.append("LEASED case: caller/loopback leaked into the peer list: %s" % peers_line)

    # --- case 3: stale lease -> FREE with warning
    stale_record = {
        "schema": SCHEMA,
        "host": "selftest_host",
        "port": 8402,
        "owner": "someone-else",
        "deck_sha": "ab" * 32,
        "start": "2026-12-01T00:00:00Z",
        "end": "2026-12-01T01:00:00Z",   # long in the past
    }
    case = _selftest_case(
        "stale lease",
        "Recv-Q  Send-Q  Local Address:Port     Peer Address:Port\n",
        stale_record, "FREE",
        expect_warn=["WARN: stale lease"],
    )
    print("case 3 stale lease -> FREE + WARN: %s" % ("PASS" if case[0] else "FAIL"))
    if not case[0]:
        failures.append("stale-lease case: %s" % case[1])

    # --- case 4: active lease -> LEASED (owner named)
    active_record = dict(stale_record, owner="someone-else",
                         start=iso(utc_now() - timedelta(minutes=5)),
                         end=iso(utc_now() + timedelta(minutes=30)))
    tmp = _selftest_tmp()
    probe_file = tmp / "probe.txt"
    probe_file.write_text("Recv-Q  Send-Q  Local Address:Port     Peer Address:Port\n", encoding="utf-8")
    lease_dir = tmp / "lease"
    lease_dir.mkdir()
    (lease_dir / "selftest_host-8402.json").write_text(json.dumps(active_record), encoding="utf-8")
    out = subprocess.run(
        [sys.executable, os.path.abspath(__file__), "--host", "selftest_host",
         "--port", "8402", "--lease-dir", str(lease_dir),
         "--probe-file", str(probe_file)],
        capture_output=True, text=True, timeout=60,
    )
    ok4 = out.returncode == 3 and out.stdout.startswith("LEASED") and "someone-else" in out.stdout
    print("case 4 active lease -> LEASED: %s" % ("PASS" if ok4 else "FAIL"))
    if not ok4:
        failures.append("active-lease case: rc=%d out=%s" % (out.returncode, out.stdout.strip()[:400]))

    # --- negative control: sabotaged parser must fail its own selftest
    tmp_sab = _selftest_tmp()
    sabotaged = tmp_sab / "window-lease.sabotaged.py"
    src = Path(os.path.abspath(__file__)).read_text(encoding="utf-8")
    marker = "    return ip, port\n"
    if src.count(marker) != 1:
        failures.append("negative control: parser marker not found (or ambiguous) — the sabotage could not be applied")
    else:
        sabotaged.write_text(
            src.replace(marker, "    return \"127.0.0.1\", 0\n"), encoding="utf-8",
        )
        out = subprocess.run([sys.executable, str(sabotaged), "--selftest"],
                             capture_output=True, text=True, timeout=120)
        neg_ok = out.returncode != 0 and "FAIL" in (out.stdout + out.stderr)
        print("negative control (sabotaged parser must go red): %s" % ("PASS" if neg_ok else "FAIL"))
        if not neg_ok:
            failures.append("negative control: sabotaged selftest did not fail (rc=%d)" % out.returncode)

    shutil.rmtree(tmp_root, ignore_errors=True)
    if failures:
        print()
        for f in failures:
            print("SELFTEST FAIL: %s" % f)
        return 1
    print()
    print("SELFTEST PASS (3 positive cases + negative control)")
    return 0


# --------------------------------------------------------------------------- main


def main() -> int:
    """Parse args, run the check or the hold, print the verdict block."""
    ap = argparse.ArgumentParser(
        description="Refuse a measurement window when the bench is in use.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=__doc__,
    )
    ap.add_argument("--host", help="bench host (e.g. 192.168.6.143); required unless --selftest")
    ap.add_argument("--port", type=int, default=8402, help="service port (default 8402)")
    ap.add_argument("--self-ip", action="append", default=[], metavar="IP",
                    help="caller IP to exclude from the peer list (repeatable; "
                         "loopback is always excluded)")
    ap.add_argument("--lease-dir", default=None,
                    help="lease record directory (default ~/.window-lease)")
    ap.add_argument("--probe-file", default=None, metavar="FILE",
                    help="read ss output from FILE instead of running ssh (hermetic)")
    ap.add_argument("--local", action="store_true",
                    help="run ss on the caller's own machine instead of ssh-ing to the bench")
    ap.add_argument("--hold", action="store_true",
                    help="acquire the lease: refuse if the bench is in use or a live lease is held by another owner")
    ap.add_argument("--owner", help="name of the driver/window holding the lease (required by --hold)")
    ap.add_argument("--deck-sha", help="sha256 of the deck for this window (required by --hold)")
    ap.add_argument("--ttl-minutes", type=int, default=DEFAULT_TTL_MINUTES,
                    help="lease record lifetime (default %d)" % DEFAULT_TTL_MINUTES)
    ap.add_argument("--json", action="store_true", help="print the machine-readable record instead of the block")
    ap.add_argument("--selftest", action="store_true",
                    help="run the hermetic selftest and exit")
    args = ap.parse_args()

    if args.selftest:
        return run_selftest()

    if not args.host:
        ap.error("--host is required (or --selftest)")

    lease_dir = args.lease_dir or os.path.expanduser("~/.window-lease")
    self_ips = set(args.self_ip)

    try:
        if args.hold:
            if not args.owner:
                raise LeaseError("--hold requires --owner")
            if not args.deck_sha:
                raise LeaseError("--hold requires --deck-sha (64 hex chars of the deck)")
            code, text = do_hold(args.host, args.port, args.owner, args.deck_sha,
                                 args.ttl_minutes, lease_dir, args.probe_file, self_ips,
                                 args.local)
            print(text)
            return code
        peers = run_probe(args.host, args.port, self_ips, args.probe_file, args.local)
        lease_path_ = lease_path(lease_dir, args.host, args.port)
        lease, lease_status = read_lease(lease_path_)
        verdict, detail, warnings = verdict_for(peers, lease, lease_status)
        if args.json:
            print(json.dumps({
                "schema": SCHEMA, "verdict": verdict, "detail": detail,
                "host": args.host, "port": args.port,
                "peers": [{"ip": ip, "port": p} for ip, p in peers],
                "lease": lease_status, "lease_owner": (lease or {}).get("owner"),
                "warnings": warnings,
            }, indent=2, sort_keys=True))
        else:
            print(render(verdict, detail, warnings, peers, lease, lease_status))
        return 0 if verdict == "FREE" else 3
    except LeaseError as exc:
        print("ERROR: %s" % exc, file=sys.stderr)
        return 4


if __name__ == "__main__":
    sys.exit(main())
