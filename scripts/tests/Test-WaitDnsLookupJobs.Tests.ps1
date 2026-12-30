#Requires -Version 7.0
<#
.SYNOPSIS
  Wait-DnsLookupJobs reports real elapsed time up to the shared deadline for job_timeout rows.
#>
BeforeAll {
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "../..")).Path
    . (Join-Path $RepoRoot "scripts/collect-dns.ps1")
}

Describe "Wait-DnsLookupJobs job_timeout duration" {
    BeforeAll {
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
        $script:outerSw = [System.Diagnostics.Stopwatch]::StartNew()
        $script:results = @(Wait-DnsLookupJobs -JobEntries $script:entries -TimeoutSec 4)
        $script:outerSw.Stop()
    }

    AfterAll {
        foreach ($entry in $script:entries) {
            Stop-Job -Job $entry.Job -ErrorAction SilentlyContinue
            Remove-Job -Job $entry.Job -Force -ErrorAction SilentlyContinue
        }
    }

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

    It "reports measured elapsed time close to the real cutoff, not a per-iteration wait" {
        $timedOut = @($script:results | Where-Object { $_.Error -eq "job_timeout" } | Sort-Object Key)
        # Both jobs hit the same shared deadline, so their reported durations must
        # be close (not ~4000ms for one and ~5ms for the next).
        [Math]::Abs($timedOut[0].LatencyMs - $timedOut[1].LatencyMs) | Should -BeLessThan 1000
        # And neither may exceed the wall clock actually spent waiting.
        foreach ($row in $timedOut) {
            $row.LatencyMs | Should -BeLessOrEqual ([int]$script:outerSw.ElapsedMilliseconds)
        }
    }
}

Describe "Wait-DnsLookupJobs timeout budget handling" {
    AfterAll {
        foreach ($job in $script:mockTestJobs) {
            Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
        }
    }

    It "rounds up remaining timeouts so jobs are not cut off before the shared deadline" {
        $script:seenTimeouts = [System.Collections.Generic.List[object]]::new()
        Mock Wait-Job {
            param($Job, $Timeout)
            $script:seenTimeouts.Add($Timeout)
            if ($script:seenTimeouts.Count -eq 1) {
                # Leave ~0.35s of a 2s budget: [int] rounding turns 0.35 into 0 (cuts early).
                Start-Sleep -Milliseconds 1600
            }
            return $null
        }
        Mock Stop-Job {}
        Mock Remove-Job {}

        $script:mockTestJobs = @(
            (Start-Job -ScriptBlock { 1 }),
            (Start-Job -ScriptBlock { 1 })
        )
        $entries = @(
            [PSCustomObject]@{ Key = "a"; Job = $script:mockTestJobs[0]; BatchTs = 1782000000; Resolver = "8.8.8.8"; Domain = "a.example" },
            [PSCustomObject]@{ Key = "b"; Job = $script:mockTestJobs[1]; BatchTs = 1782000000; Resolver = "8.8.8.8"; Domain = "b.example" }
        )
        $results = @(Wait-DnsLookupJobs -JobEntries $entries -TimeoutSec 2)

        $script:seenTimeouts.Count | Should -Be 2
        foreach ($t in $script:seenTimeouts) {
            ($t -is [int]) | Should -BeTrue
            $t | Should -BeGreaterThan 0
        }
        # ~0.35s remaining must still wait 1s (up to/past the deadline), never 0.
        $script:seenTimeouts[1] | Should -Be 1

        foreach ($row in $results) {
            $row.Error | Should -Be "job_timeout"
        }
    }
}
