#Requires -Version 7.0
<#
.SYNOPSIS
  Wait-DnsLookupJobs reports the shared batch deadline duration for job_timeout rows.
#>
BeforeAll {
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "../..")).Path
    . (Join-Path $RepoRoot "scripts/collect-dns.ps1")

    $script:fastJob = Start-Job -ScriptBlock {
        Start-Sleep -Milliseconds 50
        return @{ LatencyMs = 50; Output = "ok" }
    }
    $script:slowJob = Start-Job -ScriptBlock { Start-Sleep -Seconds 30 }
    $script:lastJob = Start-Job -ScriptBlock { Start-Sleep -Seconds 30 }
    $script:entries = @(
        [PSCustomObject]@{ Key = "a"; Job = $script:fastJob; BatchTs = 1782000000; Resolver = "8.8.8.8"; Domain = "a.example" },
        [PSCustomObject]@{ Key = "b"; Job = $script:slowJob; BatchTs = 1782000000; Resolver = "8.8.8.8"; Domain = "b.example" },
        [PSCustomObject]@{ Key = "c"; Job = $script:lastJob; BatchTs = 1782000000; Resolver = "8.8.8.8"; Domain = "c.example" }
    )
    $script:results = @(Wait-DnsLookupJobs -JobEntries $script:entries -TimeoutSec 4)
}

AfterAll {
    foreach ($entry in $script:entries) {
        Stop-Job -Job $entry.Job -ErrorAction SilentlyContinue
        Remove-Job -Job $entry.Job -Force -ErrorAction SilentlyContinue
    }
}

Describe "Wait-DnsLookupJobs job_timeout duration" {
    It "keeps the completed job's measured latency" {
        $fast = $script:results | Where-Object Key -eq "a"
        $fast.Error | Should -BeNullOrEmpty
        $fast.LatencyMs | Should -BeGreaterThan 0
    }

    It "reports the full batch deadline for every job cut off by that shared deadline" {
        $timedOut = @($script:results | Where-Object { $_.Error -eq "job_timeout" })
        $timedOut.Count | Should -Be 2
        foreach ($row in $timedOut) {
            $row.LatencyMs | Should -BeGreaterOrEqual 4000
        }
    }
}
