#Requires -Version 7.0
# Count tracked and non-ignored untracked documents, without traversing caches.
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$trees = git -C $repo -c core.quotePath=false worktree list --porcelain
if ($LASTEXITCODE) { throw 'Cannot enumerate worktrees' }
foreach ($line in $trees) {
    if (!$line.StartsWith('worktree ')) { continue }
    $root = $line.Substring(9)
    $files = git -C $root -c core.quotePath=false ls-files --cached --others --exclude-standard
    if ($LASTEXITCODE) { throw "Cannot inventory $root" }
    foreach ($file in $files) {
        $kind = switch -Regex ($file) {
            '(^|/)(AGENTS|CLAUDE|GEMINI|SKILL|AGENT|copilot-instructions)\.md$|\.mdc$|(^|/)\.(cursor|agents|claude|codex|windsurf|clinerules|github/(instructions|prompts|agents))(/|rules|$)|\.(instructions|prompt)\.' { 'instructions'; break }
            '(^|/)(DEVLOG|.*\d{8}.*)\.md$|^docs/experiment/.*\.md$' { 'record'; break }
            '(^|/)README(\.en)?\.md$' { 'readme'; break }
            '\.(mdx?|rst|adoc)$' { 'reference'; break }
        }
        if (!$kind) { continue }
        $content = [IO.File]::ReadAllText((Join-Path $root $file))
        [pscustomobject]@{
            Root = $root
            File = $file
            Kind = $kind
            Characters = $content.Replace("`r`n","`n").Length
        }
    }
}
