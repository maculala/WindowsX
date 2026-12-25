# Core X M0: compare memory attribution snapshots (c80, c79, xlite).
# Usage: python scripts/m0-diff.py [--dir run/m0-reports] [--out docs/measurements/M0]
# Reads c80.json, c79.json, xlite.json, prints markdown tables and writes summary.md.
import argparse
import json
import os

SYSTEMS = [("c80", "C80"), ("c79", "C79"), ("xlite", "X-Lite")]


def mb(n):
    if n is None:
        return "n/a"
    return "%.1f" % (n / 1024.0 / 1024.0)


def mb_from_mb(v):
    if v is None:
        return "n/a"
    return "%.1f" % v


def load(directory, key):
    path = os.path.join(directory, key + ".json")
    with open(path, "r", encoding="utf-8") as f:
        return json.load(f)


def proc_rows(d, exclude_collector=True):
    rows = []
    for p in d.get("processes", []):
        if exclude_collector and p.get("isCollector"):
            continue
        rows.append(p)
    return rows


def by_name(d, exclude_collector=True):
    agg = {}
    for p in proc_rows(d, exclude_collector):
        ws = p.get("workingSetBytes") or 0
        priv = p.get("privateBytes") or 0
        name = p.get("name") or "?"
        a = agg.setdefault(name, {"count": 0, "ws": 0, "priv": 0})
        a["count"] += 1
        a["ws"] += ws
        a["priv"] += priv
    return agg


def svc_running(d):
    return sorted(s["baseName"] for s in d.get("services", []) if s.get("state") == "Running")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", default=os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "run", "m0-reports"))
    ap.add_argument("--out", default="")
    args = ap.parse_args()
    data = {}
    for key, label in SYSTEMS:
        data[key] = load(args.dir, key)

    out = []
    def w(line=""):
        out.append(line)

    w("# Core X M0 - memory attribution tables")
    w()
    w("Snapshots: c80.json = C80 post-reboot; c79.json = C79 post-reboot; xlite.json = X-Lite final (BIOS).")
    w("Collector: corex/m0-memory.v1; see docs/measurements/M0/README.md for first-boot numbers and caveats.")
    w()

    # 1. system
    w("## 1. System and memory")
    w()
    w("| Metric | C80 | C79 | X-Lite |")
    w("|---|---:|---:|---:|")
    def row(label, fn):
        w("| " + label + " | " + " | ".join(fn(data[k]) for k, _ in SYSTEMS) + " |")
    row("OS caption", lambda d: d["os"]["caption"])
    row("Build", lambda d: d["os"]["buildNumber"])
    row("Firmware", lambda d: d["firmware"]["firmware"])
    row("Secure Boot", lambda d: str(d["firmware"].get("secureBoot")))
    row("RAM total, MB", lambda d: mb_from_mb(d["performanceInfo"]["physicalTotalMB"]))
    row("Used (GetPerformanceInfo), MB", lambda d: mb_from_mb(d["performanceInfo"]["usedMB"]))
    row("Collector self at sample, MB", lambda d: mb_from_mb(d["performanceInfo"].get("collectorSelfWorkingSetBytesAtSample", 0) / 1048576.0))
    row("Used excluding collector self, MB", lambda d: mb_from_mb(d["performanceInfo"].get("usedExcludingCollectorSelfMB")))
    row("Commit total, MB", lambda d: mb_from_mb(d["performanceInfo"]["commitTotalMB"]))
    row("SystemCache (GetPerformanceInfo), MB", lambda d: mb_from_mb(d["performanceInfo"]["systemCacheMB"]))
    row("KernelPaged, MB", lambda d: mb_from_mb(d["performanceInfo"]["kernelPagedMB"]))
    row("KernelNonpaged, MB", lambda d: mb_from_mb(d["performanceInfo"]["kernelNonpagedMB"]))
    row("KernelTotal, MB", lambda d: mb_from_mb(d["performanceInfo"]["kernelTotalMB"]))
    row("PoolPaged (counter), MB", lambda d: mb(d["memoryCounters"].get("PoolPagedBytes")))
    row("PoolNonpaged (counter), MB", lambda d: mb(d["memoryCounters"].get("PoolNonpagedBytes")))
    row("PoolPagedResident, MB", lambda d: mb(d["memoryCounters"].get("PoolPagedResidentBytes")))
    row("CacheBytes (counter), MB", lambda d: mb(d["memoryCounters"].get("CacheBytes")))
    row("SystemCacheResident, MB", lambda d: mb(d["memoryCounters"].get("SystemCacheResidentBytes")))
    row("SystemDriverTotal, MB", lambda d: mb(d["memoryCounters"].get("SystemDriverTotalBytes")))
    row("SystemDriverResident, MB", lambda d: mb(d["memoryCounters"].get("SystemDriverResidentBytes")))
    row("Processes (Get-Process)", lambda d: str(d["processSummary"]["processCount"]))
    row("PerfProcessCount", lambda d: str(d["processSummary"].get("perfProcessCount")))
    row("Threads (sum)", lambda d: str(d["processSummary"]["threadsTotal"]))
    row("Handles (sum)", lambda d: str(d["processSummary"]["handlesTotal"]))
    row("Services total", lambda d: str(d["serviceSummary"]["total"]))
    row("Services running", lambda d: str(d["serviceSummary"]["running"]))
    row("Per-user services (normalized)", lambda d: str(d["serviceSummary"]["perUserCount"]))
    row("svchost processes", lambda d: str(d["svchostSummary"]["processCount"]))
    row("svchost WS, MB", lambda d: mb_from_mb(d["svchostSummary"]["workingSetMB"]))
    row("svchost services attached", lambda d: str(d["svchostSummary"]["servicesAttached"]))
    row("SvcHostSplitThresholdInKB", lambda d: str(d["memoryManagement"].get("svcHostSplitThresholdInKB")))
    row("MemoryCompression", lambda d: str(d["mmAgent"].get("MemoryCompression")))
    row("PageCombining", lambda d: str(d["mmAgent"].get("PageCombining")))
    row("VBS status (0 off / 1 on / 2 running)", lambda d: str(d["vbsHvci"]["deviceGuard"].get("VirtualizationBasedSecurityStatus")))
    row("SecurityServicesRunning", lambda d: str(d["vbsHvci"]["deviceGuard"].get("SecurityServicesRunning")))
    row("hypervisorlaunchtype", lambda d: str(d["vbsHvci"].get("hypervisorLaunchType")))
    row("Collector elevated", lambda d: str(d.get("collector", {}).get("elevated")))
    row("DriverQuery ok", lambda d: str(d.get("driverQuery", {}).get("ok")))
    row("poolmon available", lambda d: str(d.get("poolmon", {}).get("available")))
    row("Errors", lambda d: "; ".join(e["where"] for e in d.get("errors", [])) or "-")
    w()

    # 2. userland decomposition
    w("## 2. Userland / kernel split (MB)")
    w()
    w("| Metric | C80 | C79 | X-Lite |")
    w("|---|---:|---:|---:|")
    def ws_sum(d, exclude_collector=True, names=None, session=None):
        total = 0
        for p in proc_rows(d, exclude_collector):
            if names is not None and p.get("name") not in names:
                continue
            if session is not None and p.get("sessionId") != session:
                continue
            total += p.get("workingSetBytes") or 0
        return total / 1048576.0
    def row2(label, fn):
        w("| " + label + " | " + " | ".join("%.1f" % fn(data[k]) for k, _ in SYSTEMS) + " |")
    row2("Sum WS all processes excl. collector", lambda d: ws_sum(d))
    row2("Sum WS svchost (excl. collector)", lambda d: ws_sum(d, names={"svchost"}))
    row2("Sum WS non-svchost userland (excl. collector)", lambda d: ws_sum(d) - ws_sum(d, names={"svchost"}))
    row2("Sum WS session 1 (userland, excl. collector)", lambda d: ws_sum(d, session=1))
    row2("Sum WS session 0 (system/services, excl. collector)", lambda d: ws_sum(d, session=0))
    row2("Sum WS collector PowerShell (all sessions)", lambda d: sum((p.get("workingSetBytes") or 0) for p in d.get("processes", []) if p.get("isCollector")) / 1048576.0)
    w()

    # 3. top process names per system
    w("## 3. Top process names by summed WorkingSet (excluding collector process)")
    w()
    for key, label in SYSTEMS:
        agg = by_name(data[key])
        w("### " + label + " (top 25)")
        w()
        w("| Process | Count | WS MB | Private MB |")
        w("|---|---:|---:|---:|")
        for name, a in sorted(agg.items(), key=lambda kv: -kv[1]["ws"])[:25]:
            w("| %s | %d | %.1f | %.1f |" % (name, a["count"], a["ws"] / 1048576.0, a["priv"] / 1048576.0))
        w()

    # 4. delta C80 vs X-Lite by process name
    w("## 4. C80 vs X-Lite: process-name WorkingSet delta (MB, excl. collector)")
    w()
    a = by_name(data["c80"])
    b = by_name(data["xlite"])
    names = sorted(set(a) | set(b), key=lambda n: -(a.get(n, {}).get("ws", 0) - b.get(n, {}).get("ws", 0)))
    w("| Process | C80 count | C80 WS | X-Lite count | X-Lite WS | Delta C80-X-Lite |")
    w("|---|---:|---:|---:|---:|---:|")
    for n in names:
        ca = a.get(n, {"count": 0, "ws": 0})
        cb = b.get(n, {"count": 0, "ws": 0})
        dlt = (ca["ws"] - cb["ws"]) / 1048576.0
        if abs(dlt) < 1.0 and ca["count"] == 0 and cb["count"] == 0:
            continue
        if ca["count"] or cb["count"]:
            w("| %s | %d | %.1f | %d | %.1f | %+.1f |" % (n, ca["count"], ca["ws"] / 1048576.0, cb["count"], cb["ws"] / 1048576.0, dlt))
    w()

    # 5. svchost groups per system
    w("## 5. svchost process groups")
    w()
    for key, label in SYSTEMS:
        w("### " + label)
        w()
        w("| PID | WS MB | Private MB | Services (normalized base names) |")
        w("|---:|---:|---:|---|")
        for g in data[key].get("svchostGroups", []):
            names_ = ", ".join(g.get("serviceBaseNames") or g.get("services") or [])
            w("| %d | %.1f | %.1f | %s |" % (g["pid"], g["workingSetMB"] or 0, g.get("privateMB") or 0, names_))
        w()

    # 6. per-user services running
    w("## 6. Per-user services: normalized names (state Running / pid)")
    w()
    per = {}
    for key, label in SYSTEMS:
        per[label] = {s["baseName"]: s for s in data[key].get("perUserServices", [])}
    allb = sorted(set().union(*[set(v) for v in per.values()]))
    w("| Base name | C80 | C79 | X-Lite |")
    w("|---|---|---|---|")
    for bn in allb:
        cells = []
        for _, label in SYSTEMS:
            s = per[label].get(bn)
            if not s:
                cells.append("-")
            else:
                cells.append("%s/%s%s" % (s.get("state"), s.get("startMode"), (" pid " + str(s.get("processId"))) if s.get("processId") else ""))
        w("| %s | %s | %s | %s |" % (bn, cells[0], cells[1], cells[2]))
    w()

    # 7. running services diff
    w("## 7. Running service names (sorted)")
    w()
    sets = {k: set(svc_running(data[k])) for k, _ in SYSTEMS}
    w("| Service | C80 | C79 | X-Lite |")
    w("|---|---|---|---|")
    for s in sorted(set().union(*sets.values())):
        w("| %s | %s | %s | %s |" % (s, "run" if s in sets["c80"] else "-", "run" if s in sets["c79"] else "-", "run" if s in sets["xlite"] else "-"))
    w()

    # 8. driver pool top per system
    w("## 8. Top drivers by Paged Pool (driverquery /v)")
    w()
    for key, label in SYSTEMS:
        w("### " + label)
        w()
        w("| Module | Paged Pool MB | Code MB | State | Start |")
        w("|---|---:|---:|---|---|")
        for x in data[key].get("driverPoolTop", [])[:10]:
            w("| %s | %.2f | %.2f | %s | %s |" % (x["module"], x["pagedPoolBytes"] / 1048576.0, x["codeBytes"] / 1048576.0, x.get("state"), x.get("startMode")))
        w()

    text = "\n".join(out) + "\n"
    if args.out:
        os.makedirs(args.out, exist_ok=True)
        path = os.path.join(args.out, "summary.md")
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
        print("wrote", path)
    else:
        print(text)


if __name__ == "__main__":
    main()
