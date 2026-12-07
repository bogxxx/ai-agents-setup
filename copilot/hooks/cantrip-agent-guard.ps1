# preToolUse guard for the cantrip orchestrator.
# - Every agent in the session: `task` may only launch cantrip agents.
# - The orchestrator itself (root session): no mutating shell commands; delegate them to a worker. File edits are
#   allowed only inside bb (BB_THREAD_ID or BB_THREAD_STORAGE set) and denied outside it.
$ErrorActionPreference = 'Stop'
$allowedAgents = @('explorer', 'planner', 'worker', 'reviewer')
$editTools = @('edit', 'create', 'apply_patch', 'str_replace_editor', 'str_replace', 'write', 'multi_edit', 'Edit', 'Write', 'MultiEdit', 'NotebookEdit')
$shellTools = @('powershell', 'bash', 'write_powershell', 'write_bash', 'Bash')
$readTools = @('view', 'grep', 'glob', 'rg', 'Read', 'Grep', 'Glob')
$readBudget = if ($env:CANTRIP_READ_BUDGET) { [int]$env:CANTRIP_READ_BUDGET } else { 30 }
$mutating = @(
    '\bgit\b[^;|&\r\n]*?\s(commit|merge|rebase|cherry-pick|revert|push|pull|reset|restore|checkout|switch|stash|am|apply|add|rm|mv|clean|tag|init|clone)\b',
    '\bgit\b[^;|&\r\n]*?\sworktree\s+(add|remove|move|prune)\b',
    '\bgit\b[^;|&\r\n]*?\sbranch\s+(-[dDmMcCf]|--(delete|move|copy|force))',
    '\bgh\s+(pr|issue)\s+(create|edit|merge|close|reopen|comment|review|ready|delete|lock|transfer|checkout)\b',
    '\bgh\s+(release|repo|label|workflow|run|secret|variable)\s+(create|delete|edit|upload|enable|disable|run|rerun|cancel|set|clone|fork)\b',
    '\bgh\s+api\b[^;|\r\n]*(-X|--method)\s*(POST|PUT|PATCH|DELETE)',
    '\b(Set-Content|Add-Content|Out-File|New-Item|Remove-Item|Move-Item|Copy-Item|Rename-Item|Clear-Content|Export-Csv|Export-Clixml|Expand-Archive|Compress-Archive|Set-ItemProperty)\b',
    '\[(System\.)?IO\.(File|Directory)\]::(Write|Append|Delete|Move|Copy|Create|Replace)',
    '-OutFile\b',
    '(?m)(^|[;&|(]\s*)\s*(rm|mv|cp|touch|mkdir|rmdir|tee|truncate|ln|del|copy|move|ren|md|rd)\s',
    '\bsed\s+-i', '\bperl\s+-\w*i',
    '(^|[^0-9&=>\-])>>?(?!\s*(\$null|/dev/null|nul\b|&))\s*\S',
    '\s--fix\b', '\s--write\b',
    '\bruff\s+format\b(?![^;|\r\n]*--(check|diff))',
    '\bblack\b(?![^;|\r\n]*--check)',
    '\b(uv\s+(add|remove|lock)|uv\s+pip\s+install|pip3?\s+install|npm\s+(install|i|ci|uninstall|update)|pnpm\s+(add|install|remove)|yarn\s+(add|install|remove)|bun\s+(add|install|remove))\b',
    '\barchgate\b[^;|\r\n]*\s(init|adr\s+(create|update|import))\b',
    # Thread storage is writable through the here-string form below, so it may only be read: never redefined or executed.
    '(?i)\$env:BB_THREAD_STORAGE\s*=',
    '(?im)(^|[^a-z0-9_-])(sh|bash|zsh|dash|ksh|source|eval|exec|python3?|node|perl|ruby|pwsh|powershell|iex|invoke-expression)[ \t][^;|&\r\n]*BB_THREAD_STORAGE',
    '(?im)(^|[;&|(])[ \t]*\.[ \t]+[^;|&\r\n]*BB_THREAD_STORAGE',
    '(?im)(^|[;&|(])[ \t]*(&[ \t]*)?"?\$\{?(env:)?BB_THREAD_STORAGE',
    '(?i)BB_THREAD_STORAGE[^;&\r\n]*\|[ \t]*(sh|bash|zsh|dash|ksh|pwsh|powershell|iex|invoke-expression)([^a-z]|$)',
    '(?im)(^|[^a-z])(alias|function|hash)[ \t]',
    '(?im)(^|[^a-z])export[ \t]+-f\b',
    '\([ \t]*\)',
    '(?im)(^|[ ;&|(])PATH=',
    # Shell interpreters, dot-sourcing and eval at command position run a file or string the guard cannot see.
    '(?im)(^|[;&|(])[ \t]*((do|then|else|!)[ \t]+|[a-z_][a-z0-9_]*=[^ \t;&|()]*[ \t]+)*["'']?([^ \t;&|()<>"'']*[/\\])?(sh|bash|zsh|dash|ksh|source|eval|exec|pwsh|powershell|iex|invoke-expression|invoke-command)["'']?([ \t;&|()<>"'']|$)',
    '(?im)(^|[;&|(])[ \t]*((do|then|else|!)[ \t]+|[a-z_][a-z0-9_]*=[^ \t;&|()]*[ \t]+)*\.[ \t]',
    # A variable or $( at command position runs a name the guard cannot read; $( and backticks run text inside arguments.
    '(?im)(^|[;&|(])[ \t]*((do|then|else|!)[ \t]+|[a-z_][a-z0-9_]*=[^ \t;&|()]*[ \t]+)*"?\$[a-z0-9_@*{(]',
    '\$\(',
    '`',
    '(?i)\$env:PATH\s*=',
    '(?i)\b(Set-Alias|New-Alias|Set-Item)\b',
    '(?im)(^|[^a-z0-9_-])(sh|bash|zsh|dash|ksh|source|eval|exec|python3?|node|perl|ruby|pwsh|powershell|iex|invoke-expression|invoke-command)[ \t]+"?\$[0-9@*{]',
    '(?im)(^|[;&|(])[ \t]*(\.|&)[ \t]+"?\$[0-9@*{]',
    '(?im)(^|[;&|(])[ \t]*"?\$[0-9@*{]',
    '(?im)(^|[;|(])[ \t]*&[ \t]+"?\$'
)
$assignmentHint = 'To hand over an assignment, write it with cat > "$BB_THREAD_STORAGE/<name>.md" <<''EOF'', the text, then EOF on its own line, then run bb plugin run role-picker spawn <role> --assignment-file "$BB_THREAD_STORAGE/<name>.md". To message a thread: `bb thread tell <id> --message-file - <<''EOF''`, the text, then EOF on its own line, or `--message-file "$BB_THREAD_STORAGE/<name>.md"`.'

# Data that never runs is not scanned: the body of a quoted heredoc piped into role-picker (spawn/ask) or
# bb thread tell/message, and a quoted heredoc written to "$BB_THREAD_STORAGE/<name>.md|txt". Bash forms apply to the bash tool,
# PowerShell here-strings to the powershell tool. Headers and every other line are scanned; anything
# that does not parse exactly (or follows an unbalanced quote, paren, continuation or other heredoc) is scanned.
# Keep in step with the awk program in cantrip-agent-guard.sh.
function Get-GuardScanText([string]$text, [bool]$shForms, [bool]$psForms, [bool]$storeOk) {
    $args_ = '([ \t][^;&|<>$`()#''"\\]*)?$'
    $rp = 'bb[ \t]+(plugin[ \t]+run[ \t]+role-picker[ \t]+(spawn|ask)|thread[ \t]+(tell|message))' + $args_
    $e1sh = '^[ \t]*' + $rp
    $e3sh = '^[ \t]*cat[ \t]+>[ \t]*"\$BB_THREAD_STORAGE/[A-Za-z0-9_][A-Za-z0-9._-]*\.(md|txt)"[ \t]*$'
    $e1ps = '^\|[ \t]*' + $rp
    $e3ps = '^\|[ \t]*set-content[ \t]+-literalpath[ \t]+"\$env:bb_thread_storage\\[a-z0-9_][a-z0-9._-]*\.(md|txt)"([ \t]+-encoding[ \t]+utf8)?[ \t]*$'
    $out = New-Object System.Collections.Generic.List[string]
    $buf = New-Object System.Collections.Generic.List[string]
    $st = 0; $tag = ''; $bad = $false
    $q = "'"
    # Storage-path forms, as in the awk program: each is a simple command at command position (see strip below).
    $safe = '[^;&|<>$`()#"' + $q + '\\]*'
    $end = '[ \t]*(;|$)'
    $pos = '(^|;)[ \t]*(do[ \t]+)?'
    $argRx = '"\$\{?(env:)?bb_thread_storage\}?[\\/][a-z0-9_$][a-z0-9._$-]*\.(md|txt)"'
    $stor = '"\$\{?(env:)?bb_thread_storage\}?[\\/][a-z0-9_][a-z0-9._-]*\.(md|txt)"'
    $fre = @(
        ($pos + 'bb[ \t]+plugin[ \t]+run[ \t]+role-picker[ \t]+spawn' + $safe + '--assignment-file[ \t]+' + $argRx + '([ \t]' + $safe + ')?' + $end),
        ($pos + 'bb[ \t]+thread[ \t]+(tell|message)[ \t]' + $safe + '--message-file[ \t]+' + $stor + '([ \t]' + $safe + ')?' + $end),
        ($pos + 'bb[ \t]+thread[ \t]+output([ \t]' + $safe + ')?[ \t]*>[ \t]*' + $stor + '([ \t]+2>&1)?' + $end),
        ($pos + '(cat|wc([ \t]+-[lwcm]+)?|head([ \t]+-n[ \t]*[0-9]+)?|tail([ \t]+-n[ \t]*\+?[0-9]+)?|sed[ \t]+-n[ \t]+' + $q + '[0-9]+(,([0-9]+|\$))?p' + $q + '|get-content([ \t]+-(literalpath|path))?)[ \t]+' + $stor + '([ \t]+-(totalcount|tail|first|last)[ \t]+[0-9]+)?' + $end)
    )
    # Exact spellings, checked after the forms: bash $BB_THREAD_STORAGE or ${BB_THREAD_STORAGE} (upper case, no env:) is checked
    # on the original text, PowerShell $env:bb_thread_storage or ${env:bb_thread_storage} on the lower-cased text.
    $sv = '(\$BB_THREAD_STORAGE|\$\{BB_THREAD_STORAGE\})'
    $pv = '(?i:\$env:bb_thread_storage|\$\{env:bb_thread_storage\})'
    $ext = '\.([Mm][Dd]|[Tt][Xx][Tt])'
    $nm = '[A-Za-z0-9_][A-Za-z0-9._-]*' + $ext
    $tsh = @(
        ('"' + $sv + '/[A-Za-z0-9_$][A-Za-z0-9._$-]*' + $ext + '"'),
        ('"' + $sv + '/' + $nm + '"'),
        ('>[ \t]*"' + $sv + '/' + $nm + '"'),
        ('"' + $sv + '/' + $nm + '"')
    )
    $tps = @(
        ('"' + $pv + '[\\/][A-Za-z0-9_$][A-Za-z0-9._$-]*' + $ext + '"'),
        ('"' + $pv + '[\\/]' + $nm + '"'),
        ('>[ \t]*"' + $pv + '[\\/]' + $nm + '"'),
        ('"' + $pv + '[\\/]' + $nm + '"')
    )
    $noq = '["' + $q + '`(\\]'
    foreach ($line in (($text -replace "`r", '') -split "`n")) {
        if ($st -eq 1) {
            if ($line -ceq $tag) { $st = 0; $buf.Clear() } else { $buf.Add($line) }
            continue
        }
        if ($st -eq 2) {
            if (-not $line.StartsWith("'@")) { $buf.Add($line); continue }
            $st = 0
            $rest = $line.Substring(2).ToLowerInvariant() -replace '^[ \t]+', ''
            if ($rest -cmatch $e1ps) { $buf.Clear(); $out.Add($rest.Substring(1)); continue }
            if ($storeOk -and $rest -cmatch $e3ps) { $buf.Clear(); continue }
            $out.AddRange($buf); $buf.Clear(); $out.Add($line); $bad = $true; continue
        }
        if (-not $bad -and $psForms -and ($line -replace '^[ \t]+|[ \t]+$', '') -ceq "@'") {
            $buf.Clear(); $buf.Add($line); $st = 2; continue
        }
        if (-not $bad -and $shForms -and $line -cmatch '<<[ \t]*''([A-Za-z_][A-Za-z0-9_]*)''[ \t]*$') {
            $head = $line.Substring(0, $line.Length - $Matches[0].Length)
            $tag = $Matches[1]
            if ($head -cmatch $e1sh) { $out.Add($head); $buf.Clear(); $st = 1; continue }
            if ($storeOk -and $head -cmatch $e3sh -and $head -notmatch '\.\.') { $buf.Clear(); $buf.Add($line); $st = 1; continue }
        }
        $count = { param($pattern) ([regex]::Matches($line, $pattern)).Count }
        if (-not $bad -and $storeOk -and ($shForms -or $psForms)) {
            for ($k = 0; $k -lt 32; $k++) {
                $l = $line.ToLowerInvariant()
                $best = -1; $bstart = 0; $blen = 0
                for ($f = 0; $f -lt 4; $f++) {
                    $m = [regex]::Match($l, $fre[$f])
                    if ($m.Success -and ($best -lt 0 -or $m.Index -lt $bstart)) { $best = $f; $bstart = $m.Index; $blen = $m.Length }
                }
                if ($best -lt 0) { break }
                if ($l.Substring(0, $bstart) -match $noq) { break }
                $chk = $line.Substring($bstart, $blen)
                if ($shForms) { $tg = $tsh[$best] } else { $tg = $tps[$best] }
                $t = [regex]::Match($chk, $tg)
                if (-not $t.Success) { break }
                $s0 = $bstart + $t.Index
                $e0 = $s0 + $t.Length
                $repl = if ($best -eq 2) { ' ' } else { 'storage_file' }
                $line = $line.Substring(0, $s0) + $repl + $line.Substring($e0)
            }
        }
        if ($line -match '<<|\\|`' -or (& $count "'") % 2 -or (& $count '"') % 2 -or (& $count '`') % 2 -or (& $count '\(') -ne (& $count '\)')) { $bad = $true }
        $out.Add($line)
    }
    if ($st) { $out.AddRange($buf) }
    return ($out -join "`n")
}

function Deny([string]$reason) {
    @{ permissionDecision = 'deny'; permissionDecisionReason = $reason } | ConvertTo-Json -Compress
    exit 0
}

try {
    $payload = [Console]::In.ReadToEnd() | ConvertFrom-Json
} catch {
    exit 0
}

$calls = @()
if ($payload.toolName) { $calls += [pscustomobject]@{ name = $payload.toolName; args = $payload.toolArgs } }
elseif ($payload.tool_name) { $calls += [pscustomobject]@{ name = $payload.tool_name; args = $payload.tool_input } }
if ($payload.toolCalls) { $calls += $payload.toolCalls }

$sessionId = if ($payload.sessionId) { [string]$payload.sessionId } else { [string]$payload.session_id }
$copilotHome = if ($env:COPILOT_HOME) { $env:COPILOT_HOME } else { Join-Path $env:USERPROFILE '.copilot' }
# Only root sessions have a session-state directory; subagent calls carry their own agent id.
$isRoot = $sessionId -and (Test-Path -LiteralPath (Join-Path (Join-Path $copilotHome 'session-state') $sessionId))
# Inside a bb thread the orchestrator may edit a small change itself; outside bb it may not edit at all.
$inBb = [bool]$env:BB_THREAD_ID -or [bool]$env:BB_THREAD_STORAGE

foreach ($call in $calls) {
    $toolArgs = $call.args
    if ($toolArgs -is [string]) { try { $toolArgs = $toolArgs | ConvertFrom-Json } catch { } }

    if ($call.name -in @('task', 'Task', 'Agent')) {
        $agentType = if ($toolArgs -and $toolArgs.PSObject.Properties['agent_type']) { [string]$toolArgs.agent_type } else { '' }
        if ($agentType -notin $allowedAgents) {
            Deny "Forbidden agent_type '$agentType'. The orchestrator may only delegate to cantrip agents: $($allowedAgents -join ', '). Built-in and default agents are not allowed. Delegate to the matching cantrip role; run verification commands with your own shell tool."
        }
        continue
    }

    if (-not $isRoot) { continue }

    if ($call.name -in $readTools) {
        $stateDir = if ($env:CANTRIP_STATE_DIR) { $env:CANTRIP_STATE_DIR } else { Join-Path ([IO.Path]::GetTempPath()) 'cantrip-guard' }
        New-Item -ItemType Directory -Force $stateDir | Out-Null
        $counter = Join-Path $stateDir "$sessionId.reads"
        $reads = 0
        if (Test-Path -LiteralPath $counter) { [int]::TryParse((Get-Content -LiteralPath $counter -Raw).Trim(), [ref]$reads) | Out-Null }
        $reads++
        Set-Content -LiteralPath $counter -Value $reads -NoNewline
        if ($reads -gt $readBudget) {
            Deny "Read budget exhausted ($readBudget view/grep/glob calls this session). Reading code is the explorer's job: delegate the question to an explorer, or ask the worker to report the hunk you need. Use git diff --stat to see what changed."
        }
        continue
    }

    if ($call.name -in $editTools -and -not $inBb) {
        Deny "Outside bb the orchestrator does not edit files. Delegate this change to a worker with a self-contained assignment (objective, files, governing ADRs, acceptance criteria)."
    }

    if ($call.name -in $shellTools) {
        $text = ''
        if ($toolArgs -is [string]) { $text = $toolArgs }
        elseif ($toolArgs) {
            foreach ($key in 'command', 'input') { if ($toolArgs.PSObject.Properties[$key]) { $text += "`n" + [string]$toolArgs.$key } }
        }
        $shForms = $call.name -cin @('bash', 'Bash')
        $psForms = $call.name -ceq 'powershell'
        try {
            $scan = Get-GuardScanText $text $shForms $psForms ([bool]$env:BB_THREAD_STORAGE)
        } catch {
            Deny 'The orchestrator could not parse this command, so it cannot tell that it is safe. Run it as a plain command.'
        }
        foreach ($pattern in $mutating) {
            if ($scan -match $pattern) {
                $editHint = if ($inBb) { ' For a small change (one file or a few lines) use the edit tool, then have it reviewed.' } else { '' }
                Deny "The orchestrator does not run shell commands that change the repository or environment: git and gh writes, deleting, moving or redirecting into files, package installs, --fix/--write (matched: '$($Matches[0].Trim())'). Delegate those to a worker.$editHint Your own shell use is limited to Archgate preflight and checks, read-only inspection (git status/diff/log/show), verification in check mode, and bb thread and role-picker commands. $assignmentHint"
            }
        }
        if ($scan -match '(?i)BB_THREAD_STORAGE|thread-storage') {
            Deny "The orchestrator does not run commands that change the repository or environment (matched: 'BB_THREAD_STORAGE'). Thread storage may only be used as a spawn --assignment-file, a bb thread tell --message-file, the target of a bb thread output redirect, or a file read by cat/head/tail/wc/sed -n/Get-Content, never redefined or executed. $assignmentHint"
        }
    }
}
exit 0
