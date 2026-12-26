$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$sdk = Join-Path $repo '.toolchain/flutter'
$cache = Join-Path $repo '.toolchain/pub-cache'
$required = (Get-Content -Raw -LiteralPath (Join-Path $repo '.fvmrc') | ConvertFrom-Json).flutter
if (!(Test-Path -LiteralPath "$sdk/bin/flutter.bat")) { throw "Prepare private Flutter $required in .toolchain/flutter first." }
foreach ($directory in @((Join-Path $repo '.toolchain'), $sdk, $cache)) {
  if ((Get-Item -LiteralPath $directory).Attributes -band [IO.FileAttributes]::ReparsePoint) {
    throw 'Patch preparation requires independent candidate SDK/cache, not a shared junction'
  }
}
$version = Get-Content -Raw -LiteralPath "$sdk/bin/cache/flutter.version.json" | ConvertFrom-Json
if ($version.frameworkVersion -ne $required) { throw 'Flutter version does not match .fvmrc' }
$env:PUB_CACHE = $cache
$env:CI = 'true'
$env:GRADLE_USER_HOME = Join-Path $repo '.toolchain/gradle-home'
$env:FLUTTER_ROOT = $sdk
$env:PATH = "$sdk/bin;$env:PATH"
& (Join-Path $PSScriptRoot 'btr_repair_git_cache.ps1')

# The upstream CI requires these exact Flutter and material_ui patches.
# Apply only to this repository's private SDK/cache. No global git config, reset,
# dependency upgrade, or shared-cache deletion from the upstream helper.
$flutterPatches = @('modal_barrier','text_selection','mouse_cursor','image_anim',
 'layout_builder','navigation_drawer','popup_menu','fab','null_safety_for_selectable_region',
 'selectable_region','editable_text','text_field','scroll_position','scrollable',
 'scrollable_gesture','draggable_scrollable_sheet','scaffold','text','text_painter',
 'sliver','double_tap_gesture','media_query','hero','sliver_list','sliver_persistent_header',
 'bottom_sheet_android','scroll_view','navigator')
foreach ($name in $flutterPatches) {
  $patch = Join-Path $repo "lib/scripts/$name.patch"
  & git -C $sdk apply --reverse --check $patch 2>$null
  if ($LASTEXITCODE -eq 0) { continue }
  & git -C $sdk apply --check $patch
  if ($LASTEXITCODE -ne 0) { throw "Patch check failed: $name" }
  & git -C $sdk apply $patch
  if ($LASTEXITCODE -ne 0) { throw "Patch failed: $name" }
  Write-Output "Applied Flutter: $name"
}
$configFile = Join-Path $repo '.dart_tool/package_config.json'
$config = Get-Content -Raw -LiteralPath $configFile | ConvertFrom-Json
function Apply-UiPatches([string]$folder, [string[]]$names) {
  $packageName = "${folder}_ui"
  $package = $config.packages | Where-Object name -eq $packageName
  if (!$package) { throw "Run flutter pub get --enforce-lockfile for $packageName first." }
  $dir = Get-Item -LiteralPath ([Uri]::new([Uri]::new($configFile), $package.rootUri).LocalPath)
  if (!$dir.FullName.StartsWith($cache + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase) -or
      ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "$packageName must be in independent candidate cache" }
  # Pin the work tree so git apply cannot skip paths outside the parent repository's prefix.
  $uiGit = @('-C', $dir.FullName, "--git-dir=$sdk/.git", "--work-tree=$($dir.FullName)")
  foreach ($name in $names) {
    $patch = Join-Path $repo "lib/scripts/$folder/$name.patch"
    & git @uiGit apply --reverse --check $patch 2>$null
    if ($LASTEXITCODE -eq 0) { continue }
    & git @uiGit apply --check $patch
    if ($LASTEXITCODE -ne 0) { throw "$packageName patch check failed: $name" }
    & git @uiGit apply $patch
    if ($LASTEXITCODE -ne 0) { throw "$packageName patch failed: $name" }
    Write-Output "Applied ${packageName}: $name"
  }
}
Apply-UiPatches material @('modal_barrier_material','navigation_drawer','popup_menu','fab',
 'text_field','scaffold','tabs','hero_controller','app_bar','flexible_space_bar','bottom_sheet_android')
Apply-UiPatches cupertino @('nav_bar')
