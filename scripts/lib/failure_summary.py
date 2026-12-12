#!/usr/bin/env python3
"""T23: what the network answered in one failure-lab case, from its core-side capture (tcpdump on lo).

    failure_summary.py <core.pcap>

Prints the signalling of the first attempt (NGAP or S1AP with the NAS inside, and Diameter for 4G), one
"frame  seconds  message" line each, then one verdict line, for example
    Result: Authentication reject after Authentication failure (MAC failure, cause #20)
    Result: Registration reject (cause #7 5GS services not allowed)
    Result: NGSetupFailure (unknown-PLMN-or-SNPN)
A NAS cause number is added to its message as "[cause #n]", a Diameter Experimental-Result as "[Diameter n]".
"""
import re
import subprocess
import sys

FIELDS = ["frame.number", "frame.time_relative", "_ws.col.Info",
          "nas-5gs.mm.5gmm_cause", "nas-eps.emm.cause", "diameter.Experimental-Result-Code"]
REJECTS = ("Authentication reject", "Registration reject", "Attach reject", "Service reject")
UE_FAILURES = ("Authentication failure",)
# The 5G Registration accept is ciphered (only "DownlinkNASTransport" shows), so the context setup that
# follows a successful registration counts too.
ACCEPTS = ("Registration accept", "Attach accept", "InitialContextSetupResponse", "PDUSessionResourceSetupRequest")
END = ("UEContextReleaseComplete", "NGSetupFailure", "S1SetupFailure")


def _clean(info: str) -> str:
    info = re.sub(r"^SACK \([^)]*\)\s*,?\s*", "", info)       # SCTP acknowledgement bundled in front
    return info.strip(" ,|")


def steps(pcap: str, first_attempt: bool = True):
    """(frame, seconds, message); with first_attempt, only up to the first UE context release or Setup Failure."""
    # The capture goes in on stdin: Ubuntu's AppArmor profile for tshark lets it open files only under /tmp.
    cmd = ["tshark", "-r", "-", "-Y", "ngap or s1ap or diameter", "-T", "fields"]
    for f in FIELDS:
        cmd += ["-e", f]
    with open(pcap, "rb") as fh:
        out = subprocess.run(cmd, stdin=fh, capture_output=True, check=True).stdout.decode(errors="replace")
    result = []
    for line in out.splitlines():
        frame, t, info, c5, c4, dia = (line.split("\t") + [""] * 6)[:6]
        info = _clean(info)
        if not info or "Device-Watchdog" in info:
            continue
        cause = (c5 or c4).split(",")[0]
        if cause:
            info += f" [cause #{cause}]"
        if dia:
            info += f" [Diameter {dia.split(',')[0]}]"
        result.append((int(frame), float(t), info))
        if first_attempt and any(e in info for e in END):
            break
    return result


def _message(info: str, name: str):
    """'Registration reject (5GS services not allowed) [cause #7]' -> ('5GS services not allowed', '7')."""
    m = re.search(re.escape(name) + r"(?: \(([^)]*)\))?", info)
    cause = re.search(r"\[cause #(\d+)\]", info)
    return (m.group(1) if m else None), (cause.group(1) if cause else None)


def verdict_from(infos) -> str:
    ue_failure = None
    for info in infos:
        for name in ("NGSetupFailure", "S1SetupFailure"):
            if name in info:
                m = re.search(r"\[[^\]]*?(?:Cause: )?(?:Misc(?:-cause)?[=:] ?)([\w-]+)\]", info)
                return f"Result: {name} ({m.group(1) if m else '?'})"
        for name in UE_FAILURES:
            if name in info:
                text, cause = _message(info, name)
                ue_failure = f"{name} ({text}, cause #{cause})" if cause else name
        for name in REJECTS:
            if name in info:
                text, cause = _message(info, name)
                if cause:
                    r = f"Result: {name} (cause #{cause} {text})"
                else:
                    r = f"Result: {name}"
                return r + (f" after {ue_failure}" if ue_failure else "")
    if any(a in info for info in infos for a in ACCEPTS):
        return "Result: no reject (UE registered)"
    return "Result: no reject found"


def verdict(pcap: str) -> str:
    """Over the whole capture: a reject in a later attempt counts when the first got no answer."""
    return verdict_from([info for _, _, info in steps(pcap, first_attempt=False)])


def main(argv) -> int:
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    for frame, t, info in steps(argv[1]):
        print(f"{frame:6d}  {t:9.3f}  {info}")
    print(verdict(argv[1]))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
