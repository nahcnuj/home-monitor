import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, it } from "vitest";

const collectPs1 = readFileSync(
  resolve(import.meta.dirname, "../../scripts/collect-dns.ps1"),
  "utf8",
);

describe("collect-dns.ps1", () => {
  it("Start-DnsLookupJob does not pass -retry=0 to nslookup", () => {
    const invoke = collectPs1.match(/\$output\s*=\s*&\s*nslookup\.exe\s*([\s\S]+?)\s*2>&1/);
    expect(invoke).not.toBeNull();
    expect(invoke![1]).not.toMatch(/-retry\s*=\s*0/i);
    expect(collectPs1).not.toMatch(/["']-retry=0["']/);
  });

  it("can be dot-sourced without running the main collection", () => {
    expect(collectPs1).toMatch(/InvocationName -eq '\.'/);
  });

  it("records job_timeout duration from batch elapsed time, not per-job remaining wait", () => {
    // Jobs share one deadline; later jobs may be cut off after a short remaining
    // wait even though they already ran until job_timeout_sec.
    expect(collectPs1).toMatch(/\$batchSw\s*=\s*\[System\.Diagnostics\.Stopwatch\]::StartNew\(\)/);
    expect(collectPs1).toMatch(/\$latencyMs\s*=\s*\[int\]\$batchSw\.ElapsedMilliseconds/);
    expect(collectPs1).not.toMatch(/-WallClock\s+\$batchSw/);
    expect(collectPs1).not.toMatch(/\$latencyMs\s*=\s*\[Math\]::Max/);
  });

  it("rounds up remaining Wait-Job timeout so jobs are not cut off before the deadline", () => {
    // Wait-Job -Timeout takes [int] and rounds to nearest (0.4s -> 0 would cut early).
    expect(collectPs1).toMatch(
      /\$waitTimeoutSec\s*=\s*if\s*\(\$remaining\s*-gt\s*0\)\s*\{\s*\[int\]\[Math\]::Ceiling\(\$remaining\)\s*\}\s*else\s*\{\s*0\s*\}/,
    );
    expect(collectPs1).toMatch(/Wait-Job\s+-Job\s+\$entry\.Job\s+-Timeout\s+\$waitTimeoutSec/);
  });
});
