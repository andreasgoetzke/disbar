#!/usr/bin/env python3
"""Summarize historical display events. Log timestamps cannot measure visible frames."""
import argparse
import datetime
import re
import subprocess

PREDICATE = """
(process == "powerd" AND eventMessage BEGINSWITH "Display state:") OR
(process == "AXVisualSupportAgent" AND
 (eventMessage CONTAINS "showing it anyway" OR eventMessage CONTAINS "Added the menu extra"))
"""


def system_wakes(lines):
    """Yield UTC times for completed full wakes, excluding scheduled requests."""
    for line in lines:
        fields = line.split(maxsplit=4)
        if len(fields) != 5 or fields[3] != "Wake":
            continue
        if fields[4].startswith(("Wake from ", "DarkWake to FullWake from ")):
            stamp = datetime.datetime.strptime(" ".join(fields[:3]), "%Y-%m-%d %H:%M:%S %z")
            yield stamp.astimezone(datetime.timezone.utc).replace(tzinfo=None)


def observations(lines, full_wakes):
    full_wakes = sorted(full_wakes)
    wake = None
    for line in lines:
        match = re.match(r"^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+)", line)
        if not match:
            continue
        time = datetime.datetime.fromisoformat(match[1])
        if "Display state: Off" in line:
            wake = None
        elif "Display state: On" in line:
            wake = time
            # pmset has second precision. Associate each wake with at most one display.
            nearby = [t for t in full_wakes if -1 <= (time - t).total_seconds() <= 10]
            if nearby:
                full_wakes.remove(max(nearby))
            label = "full wake nearby" if nearby else "system wake unconfirmed"
            yield time, f"display on ({label})", 0
        elif wake is not None:
            delta = round((time - wake).total_seconds() * 1000)
            if 0 <= delta <= 10000:
                if "showing it anyway" in line:
                    yield time, "hidden state overridden", delta
                elif "Added the menu extra" in line:
                    yield time, "item added", delta


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--last", default="2h", help="log interval, e.g. 30m or 2h")
    args = parser.parse_args()
    result = subprocess.run(["/usr/bin/log", "show", "--style", "compact", "--timezone", "UTC", "--last",
                             args.last, "--predicate", PREDICATE], check=True,
                            stdout=subprocess.PIPE, text=True)
    with subprocess.Popen(["/usr/bin/pmset", "-g", "log"], stdout=subprocess.PIPE,
                          text=True, errors="replace") as power:
        wakes = list(system_wakes(power.stdout))
        if power.wait():
            parser.error("Could not read power history")
    print("UTC time                 Since display on   Event (10 s observation window)")
    for timestamp, event, elapsed in observations(result.stdout.splitlines(), wakes):
        print(f"{timestamp.isoformat(' ', timespec='milliseconds')}  {elapsed:6} ms          {event}")
