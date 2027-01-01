#Requires -Version 5.1

<#
.SYNOPSIS
    Per-user, zero-UAC Windows uninstaller for Stelc.

.DESCRIPTION
    Removes only files and directories recorded in .stelc-install-manifest.json
    (plus stale tombstones and empty owned parent directories) and removes the
    Stelc bin entry from HKCU\Environment\Path while preserving REG_EXPAND_SZ
    and broadcasting WM_SETTINGCHANGE("Environment").

    Preserves %LOCALAPPDATA%\stelc (caches, toolchain probes, keys) unless
    -PurgeCache is explicitly passed.

.EXAMPLE
    pwsh -File "%LOCALAPPDATA%\Programs\Stelc\uninstall.ps1"

.EXAMPLE
    pwsh -File tools/install/uninstall.ps1 -InstallRoot C:\tmp\stelc-test -NoPathUpdate
#>
[CmdletBinding()]
param(
    [string]$InstallRoot = "",
    [switch]$NoPathUpdate,
    [switch]$PurgeCache,
    [string]$EnvRegistrySubKey = "Environment"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# ---------------------------------------------------------------------------
# Pure helpers (safe to unit-test by dot-sourcing tools/install/uninstall.ps1)
# ---------------------------------------------------------------------------

function Remove-StelcTrailingSeparators {
    <#
    .SYNOPSIS
        Trims trailing backslashes from a normalized Windows path while keeping the
        rooted separator on both X:\ and \\?\X:\ drive roots.
    #>
    param([AllowNull()][AllowEmptyString()][string]$Path)

    if ([string]::IsNullOrEmpty($Path) -or -not $Path.EndsWith('\')) { return $Path }
    $trimmed = $Path.TrimEnd('\')
    if ($trimmed -match '^(?:\\\\\?\\)?[A-Za-z]:$') { return $trimmed + '\' }
    if ([string]::IsNullOrEmpty($trimmed)) { return $Path }
    return $trimmed
}

function Normalize-StelcUninstallPathSegment {
    param([string]$Segment)
    if ($null -eq $Segment) { return "" }
    $s = $Segment.Trim()
    if ($s.Length -ge 2 -and $s.StartsWith('"') -and $s.EndsWith('"')) {
        $s = $s.Substring(1, $s.Length - 2).Trim()
    }
    if ($s.Length -eq 0) { return "" }
    $s = $s.Replace('/', '\')
    return Remove-StelcTrailingSeparators -Path $s
}

function Remove-StelcUserPathEntry {
    <#
    .SYNOPSIS
        Pure user PATH entry removal matching raw or expanded forms case-insensitively
        while preserving every remaining %VAR% entry verbatim.
    #>
    param(
        [AllowEmptyString()]
        [string]$RawPath,
        [Parameter(Mandatory = $true)]
        [string[]]$EntriesToRemove
    )

    $targets = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($e in $EntriesToRemove) {
        if ([string]::IsNullOrWhiteSpace($e)) { continue }
        $nr = Normalize-StelcUninstallPathSegment $e
        if ($nr.Length -gt 0) { [void]$targets.Add($nr) }
        $ne = Normalize-StelcUninstallPathSegment ([System.Environment]::ExpandEnvironmentVariables($nr))
        if ($ne.Length -gt 0) { [void]$targets.Add($ne) }
    }

    $kept = New-Object System.Collections.Generic.List[string]
    $removed = $false

    if (-not [string]::IsNullOrEmpty($RawPath)) {
        foreach ($piece in ($RawPath -split ';')) {
            $trimmed = $piece.Trim()
            if ($trimmed.Length -eq 0) { continue }
            $normRaw = Normalize-StelcUninstallPathSegment $trimmed
            $normExp = Normalize-StelcUninstallPathSegment ([System.Environment]::ExpandEnvironmentVariables($trimmed))
            if ($targets.Contains($normRaw) -or $targets.Contains($normExp)) {
                $removed = $true
                continue
            }
            $kept.Add($trimmed)
        }
    }

    return [pscustomobject]@{
        Changed  = $removed
        NewValue = ($kept -join ';')
    }
}

function Test-StelcPathInsideRoot {
    param(
        [Parameter(Mandatory = $true)][string]$RootFull,
        [Parameter(Mandatory = $true)][string]$RelativePath
    )

    if ([string]::IsNullOrWhiteSpace($RelativePath)) { return $false }
    $rel = $RelativePath.Replace('/', '\')
    if ($rel.StartsWith('\') -or $rel.Contains(':')) { return $false }
    $rootWithSep = $RootFull.TrimEnd('\') + '\'
    $candidate = [System.IO.Path]::GetFullPath((Join-Path $RootFull $rel))
    return $candidate.StartsWith($rootWithSep, [System.StringComparison]::OrdinalIgnoreCase)
}

function ConvertTo-StelcExtendedPath {
    <#
    .SYNOPSIS
        Returns the Win32 extended-length form (\\?\ or \\?\UNC\) of an absolute
        Windows drive or UNC path so .NET Framework / Windows PowerShell 5.1 APIs can
        access paths deeper than MAX_PATH without requiring LongPathsEnabled.
        Leaves extended, device, relative, missing, and non-Windows paths unchanged.
    #>
    param([AllowNull()][AllowEmptyString()][string]$Path)

    if ([string]::IsNullOrEmpty($Path)) { return $Path }
    if ($Path.StartsWith('\\?\')) { return $Path }
    if ($Path.StartsWith('\\.\')) { return $Path }
    if ($Path.StartsWith('\\')) { return '\\?\UNC\' + $Path.Substring(2) }
    if ($Path.Length -ge 3 -and [char]::IsLetter($Path[0]) -and $Path[1] -eq ':' -and $Path[2] -eq '\') {
        return '\\?\' + $Path
    }
    return $Path
}

function Get-StelcNormalizedExtendedPath {
    <#
    .SYNOPSIS
        Normalizes an absolute path to extended-length form and trims trailing
        separators except on a drive root (\\?\X:\), which keeps its rooted
        separator for attribute checks. Pure path normalization; no filesystem access.
    #>
    param([AllowNull()][AllowEmptyString()][string]$Path)

    if ([string]::IsNullOrEmpty($Path)) { return $Path }
    $ext = if ($Path.StartsWith('\\?\') -or $Path.StartsWith('\\.\')) {
        $Path
    } else {
        ConvertTo-StelcExtendedPath -Path ([System.IO.Path]::GetFullPath($Path))
    }
    return Remove-StelcTrailingSeparators -Path $ext
}

function Resolve-StelcUninstallFileSystemPath {
    <#
    .SYNOPSIS
        Resolves a filesystem path against PowerShell's current location rather
        than the process working directory, allowing paths that
        do not exist yet and rejecting non-FileSystem PowerShell providers.
        Matches Resolve-StelcFileSystemPath in install.ps1 because
        uninstall.ps1 is distributed standalone.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [string]$ParameterName = "Path"
    )

    if ($Path.StartsWith('\\?\', [System.StringComparison]::Ordinal) -or $Path.StartsWith('\\.\', [System.StringComparison]::Ordinal)) {
        return $Path
    }
    if ($Path.StartsWith('\\', [System.StringComparison]::Ordinal) -or $Path.StartsWith('//', [System.StringComparison]::Ordinal)) {
        try {
            return [System.IO.Path]::GetFullPath($Path)
        } catch {
            throw "Invalid -$ParameterName '$Path': $($_.Exception.Message)"
        }
    }
    $provider = $null
    $drive = $null
    try {
        $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path, [ref]$provider, [ref]$drive)
    } catch {
        $ex = $_.Exception
        $isDriveMissing = $false
        while ($null -ne $ex) {
            if ($ex -is [System.Management.Automation.DriveNotFoundException]) {
                $isDriveMissing = $true
                break
            }
            $ex = $ex.InnerException
        }
        if ($isDriveMissing -and $Path -match '\A[A-Za-z]:[\\/]') {
            try {
                return [System.IO.Path]::GetFullPath($Path)
            } catch {
                throw "Invalid -$ParameterName '$Path': $($_.Exception.Message)"
            }
        }
        throw "Invalid -$ParameterName '$Path': $($_.Exception.Message)"
    }
    if ($null -eq $provider -or $provider.Name -ne "FileSystem") {
        $providerName = if ($null -ne $provider) { $provider.Name } else { "unknown" }
        throw "Invalid -$ParameterName '$Path': resolves to PowerShell provider '$providerName', expected 'FileSystem'."
    }
    if ([string]::IsNullOrWhiteSpace($resolved)) {
        throw "Invalid -$ParameterName '$Path': resolved to an empty filesystem path."
    }
    if ($resolved.StartsWith('\\?\', [System.StringComparison]::Ordinal) -or $resolved.StartsWith('\\.\', [System.StringComparison]::Ordinal)) {
        return $resolved
    }
    try {
        return [System.IO.Path]::GetFullPath($resolved)
    } catch {
        throw "Invalid -$ParameterName '$Path': $($_.Exception.Message)"
    }
}

function Get-StelcAttributesOrNull {
    <#
    .SYNOPSIS
        Returns GetAttributes for a rooted path, or $null when the path does not exist.
        Re-throws every other filesystem error (for example access denied) unchanged.
    #>
    param([Parameter(Mandatory = $true)][string]$Path)

    try {
        return [System.IO.File]::GetAttributes($Path)
    } catch {
        $ex = $_.Exception
        while ($null -ne $ex) {
            if ($ex -is [System.IO.FileNotFoundException] -or $ex -is [System.IO.DirectoryNotFoundException]) {
                return $null
            }
            $ex = $ex.InnerException
        }
        throw
    }
}

function Get-StelcOwnedPathChain {
    <#
    .SYNOPSIS
        Pure path construction for owned-root cleanup: normalizes Root and Path to
        extended form (keeping drive roots rooted), verifies Path is strictly inside
        Root, and returns rooted ancestors with single-separator child joins.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$Path
    )

    $rootExt = Get-StelcNormalizedExtendedPath -Path $Root
    $pathExt = Get-StelcNormalizedExtendedPath -Path $Path
    if ([string]::IsNullOrEmpty($rootExt)) {
        throw "Refusing recursive cleanup: invalid owned root '$Root'."
    }
    $rootPrefix = if ($rootExt.EndsWith('\')) { $rootExt } else { $rootExt + '\' }
    if (-not $pathExt.StartsWith($rootPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing recursive cleanup outside owned root '$Root': '$Path'."
    }
    $rel = $pathExt.Substring($rootPrefix.Length)
    if ([string]::IsNullOrEmpty($rel)) {
        throw "Refusing recursive cleanup of the owned root itself: '$Root'."
    }
    $segments = $rel.Split('\')
    $ancestors = New-Object System.Collections.Generic.List[string]
    $ancestors.Add($rootExt)
    $current = $rootExt
    for ($i = 0; $i -lt $segments.Length - 1; $i++) {
        $seg = $segments[$i]
        if ([string]::IsNullOrEmpty($seg) -or $seg -eq '.' -or $seg -eq '..') {
            throw "Refusing recursive cleanup with invalid path component in '$Path'."
        }
        $current = if ($current.EndsWith('\')) { $current + $seg } else { $current + '\' + $seg }
        $ancestors.Add($current)
    }
    return [pscustomobject]@{
        RootPath     = $rootExt
        FullPath     = $pathExt
        RelativePath = $rel
        Ancestors    = @($ancestors)
    }
}

function Assert-StelcOwnedPathChainSafe {
    <#
    .SYNOPSIS
        Validates that Path is strictly inside Root and that Root and every
        intermediate directory before Path is not a reparse point. Uses the
        rooted extended-length chain from Get-StelcOwnedPathChain so drive roots
        and paths beyond MAX_PATH are inspected correctly under PS 5.1.
        Throws (fails closed) before any destructive operation.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$Path
    )

    $chain = Get-StelcOwnedPathChain -Root $Root -Path $Path
    foreach ($ancestor in $chain.Ancestors) {
        $attrs = Get-StelcAttributesOrNull -Path $ancestor
        if ($null -eq $attrs) { return }
        if (($attrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Refusing recursive cleanup through reparse point '$ancestor'."
        }
    }
}

function Assert-StelcSupportedInstallRoot {
    <#
    .SYNOPSIS
        Rejects an existing installation root that is itself a reparse point
        (junction, symlink, mount point) before any install or uninstall mutation.
        A missing root is allowed; reparse points at/below the root are rejected
        separately by Assert-StelcOwnedPathChainSafe before recursive cleanup.
    #>
    param([Parameter(Mandatory = $true)][string]$Root)

    $rootExt = Get-StelcNormalizedExtendedPath -Path $Root
    if ([string]::IsNullOrEmpty($rootExt)) { return }
    $attrs = Get-StelcAttributesOrNull -Path $rootExt
    if ($null -eq $attrs) { return }
    if (($attrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Refusing to use installation root '$Root': it is a reparse point (junction or symlink), which is not supported."
    }
}

function Assert-StelcDestinationPathChainSafe {
    <#
    .SYNOPSIS
        Rejects a destination path when Root, any intermediate ancestor, or (with
        -IncludePath) the destination itself is a reparse point. Fails closed before
        install/uninstall mutation. Missing paths are allowed.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$Path,
        [switch]$IncludePath
    )

    $chain = Get-StelcOwnedPathChain -Root $Root -Path $Path
    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($ancestor in $chain.Ancestors) { $candidates.Add($ancestor) }
    if ($IncludePath) { $candidates.Add($chain.FullPath) }
    foreach ($candidate in $candidates) {
        $attrs = Get-StelcAttributesOrNull -Path $candidate
        if ($null -eq $attrs) { return }
        if (($attrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Refusing to use destination '$Path': '$candidate' is a reparse point (junction or symlink), which is not supported."
        }
    }
}

function ConvertTo-StelcManifestEntries {
    <#
    .SYNOPSIS
        Validates, normalizes, and deduplicates a single manifest path list
        (owned_files, owned_dirs, or owned_tombstones) strictly inside Root.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)]$Manifest,
        [Parameter(Mandatory = $true)][string]$PropertyName
    )

    $rootNorm = Remove-StelcTrailingSeparators -Path ([System.IO.Path]::GetFullPath($Root))
    $rootPrefix = if ($rootNorm.EndsWith('\')) { $rootNorm } else { $rootNorm + '\' }
    $items = New-Object System.Collections.Generic.List[object]
    $seen = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    $prop = $Manifest.PSObject.Properties[$PropertyName]
    if ($null -eq $prop) { return @() }
    foreach ($entry in @($prop.Value)) {
        if ($null -eq $entry -or $entry -isnot [string]) {
            throw "Refusing unsafe manifest $PropertyName entry: '$entry'"
        }
        $relStr = $entry.Replace('/', '\')
        if ([string]::IsNullOrWhiteSpace($relStr) -or -not (Test-StelcPathInsideRoot -RootFull $rootNorm -RelativePath $relStr)) {
            throw "Refusing unsafe manifest $PropertyName entry: '$entry'"
        }
        foreach ($seg in $relStr.Split('\')) {
            if ($seg.Length -gt 0 -and (
                $seg.EndsWith('.', [System.StringComparison]::Ordinal) -or
                $seg.EndsWith(' ', [System.StringComparison]::Ordinal))) {
                throw "Refusing unsafe manifest $PropertyName entry: '$entry'"
            }
        }
        $full = Remove-StelcTrailingSeparators -Path ([System.IO.Path]::GetFullPath((Join-Path $rootNorm $relStr)))
        if (-not $full.StartsWith($rootPrefix, [System.StringComparison]::OrdinalIgnoreCase) -or $full.Length -le $rootPrefix.Length) {
            throw "Refusing unsafe manifest $PropertyName entry: '$entry'"
        }
        $fullAgain = Remove-StelcTrailingSeparators -Path ([System.IO.Path]::GetFullPath($full))
        if (-not $fullAgain.Equals($full, [System.StringComparison]::Ordinal)) {
            throw "Refusing unsafe manifest $PropertyName entry: '$entry'"
        }
        $relNorm = $full.Substring($rootPrefix.Length)
        if ($seen.Add($relNorm)) {
            $items.Add([pscustomobject]@{
                Raw     = $relStr
                Full    = $full
                RelNorm = $relNorm
                Ext     = ConvertTo-StelcExtendedPath -Path $full
            })
        }
    }
    return $items.ToArray()
}

function Assert-StelcManifestDestinationsSafe {
    <#
    .SYNOPSIS
        Preflights bin, share\stelc, manifest-owned destinations and the recorded
        std-store slot before any install or uninstall mutation. Rejects missing-safe
        containment, unsafe manifest entries, and reparse points on destination paths
        or their ancestors.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [AllowNull()]$Manifest,
        [switch]$ReturnEntries
    )

    $rootNorm = Remove-StelcTrailingSeparators -Path ([System.IO.Path]::GetFullPath($Root))
    foreach ($relDir in @("bin", "share", "share\stelc")) {
        $fullDir = Remove-StelcTrailingSeparators -Path ([System.IO.Path]::GetFullPath((Join-Path $rootNorm $relDir)))
        Assert-StelcDestinationPathChainSafe -Root $rootNorm -Path $fullDir -IncludePath
    }
    $normalizedEntries = @{
        owned_files      = @()
        owned_dirs       = @()
        owned_tombstones = @()
    }
    if ($null -eq $Manifest) {
        if ($ReturnEntries) { return $normalizedEntries }
        return
    }
    foreach ($propName in @("owned_files", "owned_dirs", "owned_tombstones")) {
        $entries = @(ConvertTo-StelcManifestEntries -Root $rootNorm -Manifest $Manifest -PropertyName $propName)
        foreach ($entry in $entries) {
            Assert-StelcDestinationPathChainSafe -Root $rootNorm -Path $entry.Full
        }
        $normalizedEntries[$propName] = $entries
    }
    $slotProp = $Manifest.PSObject.Properties['std_store_slot']
    if ($null -ne $slotProp) {
        if ($null -eq $slotProp.Value -or $slotProp.Value -isnot [string]) {
            throw "Refusing unsafe manifest std_store_slot entry: '$($slotProp.Value)'"
        }
        $slotRaw = $slotProp.Value
        if ($slotRaw.Length -eq 0) {
            if ($ReturnEntries) { return $normalizedEntries }
            return
        }
        $invalidChars = [System.IO.Path]::GetInvalidFileNameChars()
        if (-not $slotRaw.Equals($slotRaw.Trim(), [System.StringComparison]::Ordinal) -or
            $slotRaw -eq "." -or
            $slotRaw -eq ".." -or
            $slotRaw.EndsWith('.', [System.StringComparison]::Ordinal) -or
            $slotRaw.Equals("std-store.current", [System.StringComparison]::OrdinalIgnoreCase) -or
            $slotRaw.Contains('\') -or
            $slotRaw.Contains('/') -or
            $slotRaw.Contains(':') -or
            $slotRaw.IndexOfAny($invalidChars) -ge 0) {
            throw "Refusing unsafe manifest std_store_slot entry: '$slotRaw'"
        }
        $slotRel = "share\stelc\$slotRaw"
        if (-not (Test-StelcPathInsideRoot -RootFull $rootNorm -RelativePath $slotRel)) {
            throw "Refusing unsafe manifest std_store_slot entry: '$slotRaw'"
        }
        $shareStelcFull = Remove-StelcTrailingSeparators -Path ([System.IO.Path]::GetFullPath((Join-Path $rootNorm "share\stelc")))
        $slotFull = Remove-StelcTrailingSeparators -Path ([System.IO.Path]::GetFullPath((Join-Path $shareStelcFull $slotRaw)))
        $slotParent = Remove-StelcTrailingSeparators -Path ([System.IO.Path]::GetDirectoryName($slotFull))
        $slotNormLeaf = [System.IO.Path]::GetFileName($slotFull)
        if ([string]::IsNullOrEmpty($slotParent) -or
            [string]::IsNullOrEmpty($slotNormLeaf) -or
            -not $slotParent.Equals($shareStelcFull, [System.StringComparison]::OrdinalIgnoreCase) -or
            -not $slotNormLeaf.Equals($slotRaw, [System.StringComparison]::Ordinal)) {
            throw "Refusing unsafe manifest std_store_slot entry: '$slotRaw'"
        }
        Assert-StelcDestinationPathChainSafe -Root $rootNorm -Path $slotFull
    }
    if ($ReturnEntries) { return $normalizedEntries }
}

function Remove-StelcPathForce {
    <#
    .SYNOPSIS
        Removes an owned file or directory tree, including paths deeper than MAX_PATH
        under Windows PowerShell 5.1. Refuses (fails closed, no changes) when Path is
        outside Root or when Root or any intermediate ancestor before Path is a reparse
        point. Unlinks junctions/reparse points at or below Path instead of traversing
        them, treats missing paths as a no-op, clears ReadOnly attributes, and lets
        locked-file errors propagate so callers keep their defer/reap semantics.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [AllowNull()][AllowEmptyString()][string]$Path
    )

    if ([string]::IsNullOrWhiteSpace($Path)) { return }
    Assert-StelcOwnedPathChainSafe -Root $Root -Path $Path
    $ext = Get-StelcNormalizedExtendedPath -Path $Path
    if ([System.IO.Directory]::Exists($ext)) {
        $attrs = [System.IO.File]::GetAttributes($ext)
        if (($attrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            [System.IO.Directory]::Delete($ext, $false)
            return
        }
        foreach ($child in [System.IO.Directory]::GetFileSystemEntries($ext)) {
            $childExt = if ($child.StartsWith('\\?\')) { $child } else { ConvertTo-StelcExtendedPath -Path $child }
            $childAttrs = [System.IO.File]::GetAttributes($childExt)
            if (($childAttrs -band [System.IO.FileAttributes]::Directory) -ne 0) {
                if (($childAttrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                    [System.IO.Directory]::Delete($childExt, $false)
                } else {
                    Remove-StelcPathForce -Root $Root -Path $childExt
                }
            } else {
                if (($childAttrs -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
                    $childAttrs = $childAttrs -band (-bnot [System.IO.FileAttributes]::ReadOnly)
                    [System.IO.File]::SetAttributes($childExt, $childAttrs)
                }
                [System.IO.File]::Delete($childExt)
            }
        }
        if (($attrs -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
            $attrs = $attrs -band (-bnot [System.IO.FileAttributes]::ReadOnly)
            [System.IO.File]::SetAttributes($ext, $attrs)
        }
        [System.IO.Directory]::Delete($ext, $false)
        return
    }
    if ([System.IO.File]::Exists($ext)) {
        $attrs = [System.IO.File]::GetAttributes($ext)
        if (($attrs -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
            $attrs = $attrs -band (-bnot [System.IO.FileAttributes]::ReadOnly)
            [System.IO.File]::SetAttributes($ext, $attrs)
        }
        [System.IO.File]::Delete($ext)
    }
}

function Assert-StelcPathNotUnexpectedDirectory {
    param(
        [Parameter(Mandatory = $true)][System.IO.FileAttributes]$Attributes,
        [Parameter(Mandatory = $true)][string]$DisplayPath
    )

    $isDir = (($Attributes -band [System.IO.FileAttributes]::Directory) -ne 0)
    $isReparse = (($Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
    if ($isDir -and -not $isReparse) {
        throw "Refusing to uninstall: expected file at '$DisplayPath', found a directory."
    }
}

function Remove-StelcFileNonRecursive {
    <#
    .SYNOPSIS
        Removes a single owned file or unlinks a file/directory reparse point
        without recursing. Fails closed if Path is a non-reparse directory,
        outside Root, or behind a reparse-point ancestor. Returns $true when
        an entry was removed and $false when it was already missing.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [AllowNull()][AllowEmptyString()][string]$Path,
        [string]$DisplayPath = ""
    )

    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    $label = if ([string]::IsNullOrEmpty($DisplayPath)) { $Path } else { $DisplayPath }
    Assert-StelcOwnedPathChainSafe -Root $Root -Path $Path
    $ext = Get-StelcNormalizedExtendedPath -Path $Path
    $attrs = Get-StelcAttributesOrNull -Path $ext
    if ($null -eq $attrs) { return $false }
    Assert-StelcPathNotUnexpectedDirectory -Attributes $attrs -DisplayPath $label
    $isDir = (($attrs -band [System.IO.FileAttributes]::Directory) -ne 0)
    $isReparse = (($attrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
    if ($isDir) {
        [System.IO.Directory]::Delete($ext, $false)
        return $true
    }
    if ((-not $isReparse) -and (($attrs -band [System.IO.FileAttributes]::ReadOnly) -ne 0)) {
        $attrs = $attrs -band (-bnot [System.IO.FileAttributes]::ReadOnly)
        [System.IO.File]::SetAttributes($ext, $attrs)
    }
    [System.IO.File]::Delete($ext)
    return $true
}

function Send-StelcUninstallSettingChange {
    if (-not ("Stelc.Win32Native" -as [type])) {
        $sig = @'
using System;
using System.Runtime.InteropServices;

namespace Stelc {
    public static class Win32Native {
        public const uint WM_SETTINGCHANGE = 0x001A;
        public const uint SMTO_ABORTIFHUNG = 0x0002;
        public static readonly IntPtr HWND_BROADCAST = new IntPtr(0xFFFF);

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        public static extern IntPtr SendMessageTimeoutW(
            IntPtr hWnd,
            uint Msg,
            UIntPtr wParam,
            string lParam,
            uint fuFlags,
            uint uTimeout,
            out UIntPtr lpdwResult
        );
    }
}
'@
        Add-Type -TypeDefinition $sig -Language CSharp | Out-Null
    }
    $result = [UIntPtr]::Zero
    [void][Stelc.Win32Native]::SendMessageTimeoutW(
        [Stelc.Win32Native]::HWND_BROADCAST,
        [Stelc.Win32Native]::WM_SETTINGCHANGE,
        [UIntPtr]::Zero,
        "Environment",
        [Stelc.Win32Native]::SMTO_ABORTIFHUNG,
        2000,
        [ref]$result
    )
}

$script:StelcTombstoneStampPattern = '\d{8}T\d{9}Z(?:-[0-9a-fA-F]{6})?'

function New-StelcTombstoneStamp {
    return [DateTime]::UtcNow.ToString("yyyyMMddTHHmmssfffZ") + "-" + ([guid]::NewGuid().ToString('N').Substring(0, 6))
}

function New-StelcTombstonePath {
    param(
        [Parameter(Mandatory = $true)][string]$ExtendedPath,
        [Parameter(Mandatory = $true)][string]$DisplayPath,
        [string]$Stamp = "",
        [switch]$PreserveExtension
    )

    if ([string]::IsNullOrEmpty($Stamp)) { $Stamp = New-StelcTombstoneStamp }
    $parentExt = [System.IO.Path]::GetDirectoryName($ExtendedPath)
    if ($PreserveExtension) {
        $stem = [System.IO.Path]::GetFileNameWithoutExtension($ExtendedPath)
        $ext = [System.IO.Path]::GetExtension($ExtendedPath)
        $tombName = ".$stem.old-$Stamp$ext"
    } else {
        $leaf = [System.IO.Path]::GetFileName($ExtendedPath)
        $tombName = ".$leaf.old-$Stamp"
    }
    if ($tombName.Length -gt 255) {
        throw (New-Object System.IO.PathTooLongException("Cannot create tombstone name longer than 255 characters: '$tombName'"))
    }
    $tombExt = if ($parentExt.EndsWith('\')) { $parentExt + $tombName } else { $parentExt + '\' + $tombName }
    $normDisplay = if ($DisplayPath.StartsWith('\\?\') -or $DisplayPath.StartsWith('\\.\')) {
        Remove-StelcTrailingSeparators -Path $DisplayPath
    } else {
        Remove-StelcTrailingSeparators -Path ($DisplayPath.Replace('/', '\'))
    }
    $parentNormal = [System.IO.Path]::GetDirectoryName($normDisplay)
    $tombDisplay = if ([string]::IsNullOrEmpty($parentNormal)) {
        $tombExt
    } elseif ($parentNormal.EndsWith('\')) {
        $parentNormal + $tombName
    } else {
        $parentNormal + '\' + $tombName
    }
    return [pscustomobject]@{
        ExtendedPath = $tombExt
        DisplayPath  = $tombDisplay
    }
}

function Test-StelcUninstallOwnedStdStoreDirName {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    if ($Name.Equals("std-store", [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    return ($Name -match '^std-store-[A-Za-z0-9._-]+-[0-9a-fA-F]{12}$')
}

function Test-StelcUninstallOwnedTombstoneItem {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][bool]$IsDirectory,
        [Parameter(Mandatory = $true)][string]$Scope,
        [string[]]$OwnedFiles = @(),
        [string[]]$OwnedDirs = @()
    )

    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    $stampPat = $script:StelcTombstoneStampPattern
    if ($Scope -eq "share-stelc") {
        if (-not $IsDirectory) { return $false }
        if ($Name -notmatch ('^\.(.+)\.old-' + $stampPat + '$')) { return $false }
        $slotName = $Matches[1]
        if (Test-StelcUninstallOwnedStdStoreDirName -Name $slotName) { return $true }
        $relDir = "share\stelc\$slotName"
        foreach ($od in $OwnedDirs) {
            if (([string]$od).Replace('/', '\').Equals($relDir, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $true
            }
        }
        return $false
    }

    if ($IsDirectory) { return $false }
    if ($Name -notmatch ('^\.(.+)\.old-' + $stampPat + '(\.[^.\\/:*?"<>|]+)?$')) { return $false }
    $origName = $Matches[1] + $(if ($Matches.ContainsKey(2) -and $null -ne $Matches[2]) { $Matches[2] } else { "" })
    $relFile = if ($Scope -eq "bin") { "bin\$origName" } else { $origName }
    foreach ($of in $OwnedFiles) {
        if (([string]$of).Replace('/', '\').Equals($relFile, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    return $false
}

function Test-StelcShouldRemoveUserPath {
    param(
        [Parameter(Mandatory = $true)]$Manifest,
        [switch]$NoPathUpdate
    )

    return (-not $NoPathUpdate) -and (($null -eq $Manifest.PSObject.Properties['path_updated']) -or [bool]$Manifest.path_updated)
}

function Test-StelcUninstallStelcBinaryTombstoneRelPath {
    <#
    .SYNOPSIS
        Returns $true when an install-root-relative path identifies an
        installer/uninstaller tombstone for a Stelc compiler executable
        (bin\.stelc[...].old-<utc>[-<hex6>].exe).
    #>
    param([AllowNull()][AllowEmptyString()][string]$RelativePath)

    if ([string]::IsNullOrWhiteSpace($RelativePath)) { return $false }
    $rel = Remove-StelcTrailingSeparators -Path ($RelativePath.Replace('/', '\'))
    if (-not $rel.StartsWith("bin\", [System.StringComparison]::OrdinalIgnoreCase)) { return $false }
    $leaf = $rel.Substring(4)
    if ($leaf.Contains('\')) { return $false }
    return ($leaf -imatch ('^\.stelc(?:-[^\\/:*?"<>|]+)?\.old-' + $script:StelcTombstoneStampPattern + '\.exe$'))
}

function Test-StelcUninstallStelcBinaryRelPath {
    <#
    .SYNOPSIS
        Returns $true when an install-root-relative path identifies a Stelc compiler
        executable (bin\stelc.exe or bin\stelc-<suffix>.exe) or its installer/uninstaller
        tombstone (bin\.stelc[...].old-<utc>[-<hex6>].exe) that may still read std-store.
    #>
    param([AllowNull()][AllowEmptyString()][string]$RelativePath)

    if ([string]::IsNullOrWhiteSpace($RelativePath)) { return $false }
    $rel = Remove-StelcTrailingSeparators -Path ($RelativePath.Replace('/', '\'))
    if (-not $rel.StartsWith("bin\", [System.StringComparison]::OrdinalIgnoreCase)) { return $false }
    $leaf = $rel.Substring(4)
    if ($leaf.Contains('\')) { return $false }
    if ($leaf -imatch '^stelc(?:-[^\\/:*?"<>|]+)?\.exe$') { return $true }
    return (Test-StelcUninstallStelcBinaryTombstoneRelPath -RelativePath $rel)
}

function Test-StelcUninstallStdStoreDirRelPath {
    <#
    .SYNOPSIS
        Returns $true when a canonical install-root-relative directory path refers to
        the manifest's active std_store_slot or an installer-owned share\stelc\std-store
        directory (legacy std-store or versioned std-store-<ver>-<sha12>).
    #>
    param(
        [AllowNull()][AllowEmptyString()][string]$RelativePath,
        [AllowNull()][AllowEmptyString()][string]$ActiveSlotName = ""
    )

    if ([string]::IsNullOrWhiteSpace($RelativePath)) { return $false }
    $rel = Remove-StelcTrailingSeparators -Path ($RelativePath.Replace('/', '\'))
    if (-not $rel.StartsWith("share\stelc\", [System.StringComparison]::OrdinalIgnoreCase)) { return $false }
    $leaf = $rel.Substring(12)
    if ($leaf.Contains('\')) { return $false }
    if (-not [string]::IsNullOrEmpty($ActiveSlotName) -and $leaf.Equals($ActiveSlotName, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $true
    }
    return (Test-StelcUninstallOwnedStdStoreDirName -Name $leaf)
}

function Test-StelcRelPathStrictAncestor {
    param(
        [Parameter(Mandatory = $true)][string]$Ancestor,
        [Parameter(Mandatory = $true)][string]$Descendant
    )

    if ($Ancestor.Length -ge $Descendant.Length) { return $false }
    return $Descendant.StartsWith($Ancestor + '\', [System.StringComparison]::OrdinalIgnoreCase)
}

function Test-StelcRelPathInsideAny {
    param(
        [Parameter(Mandatory = $true)][string]$RelativePath,
        [AllowEmptyCollection()][string[]]$Prefixes
    )

    foreach ($pref in $Prefixes) {
        if ($RelativePath.StartsWith($pref, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    return $false
}

function Test-StelcUninstallLockException {
    param([Parameter(Mandatory = $true)]$ErrorRecord)

    $seen = New-Object System.Collections.Generic.List[object]
    $queue = New-Object System.Collections.Generic.Queue[object]
    if ($null -ne $ErrorRecord.Exception) { $queue.Enqueue($ErrorRecord.Exception) }
    $sawLock = $false
    while ($queue.Count -gt 0) {
        $ex = $queue.Dequeue()
        if ($null -eq $ex) { continue }
        $alreadySeen = $false
        foreach ($s in $seen) {
            if ([object]::ReferenceEquals($s, $ex)) {
                $alreadySeen = $true
                break
            }
        }
        if ($alreadySeen) { continue }
        $seen.Add($ex)
        if ($ex -is [System.IO.PathTooLongException] -or $ex -is [System.IO.FileNotFoundException] -or $ex -is [System.IO.DirectoryNotFoundException]) {
            return $false
        }
        if ($ex -is [System.IO.IOException] -or $ex -is [System.UnauthorizedAccessException]) {
            $sawLock = $true
        }
        if ($null -ne $ex.InnerException) { $queue.Enqueue($ex.InnerException) }
        $erProp = $ex.PSObject.Properties['ErrorRecord']
        if ($null -ne $erProp -and $null -ne $erProp.Value -and $null -ne $erProp.Value.Exception) {
            $queue.Enqueue($erProp.Value.Exception)
        }
    }
    return $sawLock
}

function Test-StelcPathMissingSafe {
    param([Parameter(Mandatory = $true)][string]$ExtendedPath)

    try {
        return ($null -eq (Get-StelcAttributesOrNull -Path $ExtendedPath))
    } catch {
        return $false
    }
}

function Assert-StelcExpectedFileKind {
    param(
        [Parameter(Mandatory = $true)][string]$ExtendedPath,
        [Parameter(Mandatory = $true)][string]$DisplayPath
    )

    try {
        $attrs = Get-StelcAttributesOrNull -Path $ExtendedPath
        if ($null -eq $attrs) { return }
        Assert-StelcPathNotUnexpectedDirectory -Attributes $attrs -DisplayPath $DisplayPath
    } catch {
        if (Test-StelcUninstallLockException -ErrorRecord $_) {
            return
        }
        throw
    }
}

function Get-StelcDirectoryEntriesExtended {
    param([Parameter(Mandatory = $true)][string]$DirPath)

    $ext = Get-StelcNormalizedExtendedPath -Path $DirPath
    $attrs = Get-StelcAttributesOrNull -Path $ext
    if ($null -eq $attrs) { return @() }
    if (($attrs -band [System.IO.FileAttributes]::Directory) -eq 0) { return @() }
    if (($attrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Refusing to enumerate reparse point directory '$DirPath'."
    }
    return @([System.IO.Directory]::GetFileSystemEntries($ext))
}

function Remove-StelcDirectoryItem {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$DirPath
    )

    try {
        Remove-StelcPathForce -Root $Root -Path $DirPath
        return $true
    } catch {
        if (Test-StelcUninstallLockException -ErrorRecord $_) {
            return $false
        }
        throw
    }
}

function Remove-StelcPathOrDefer {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$ExtendedPath,
        [Parameter(Mandatory = $true)][string]$DisplayPath,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()]$DeferredSet,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()]$DeferredFiles,
        [switch]$AllowDirectory,
        [switch]$RenameOnLock,
        [string]$TombstoneStamp = "",
        [string]$WarnLabel = ""
    )

    if ($DeferredSet.Contains($ExtendedPath)) {
        return [pscustomobject]@{ Status = "AlreadyDeferred" }
    }
    $label = if ([string]::IsNullOrEmpty($WarnLabel)) { $DisplayPath } else { $WarnLabel }
    $confirmedNonDir = $false
    try {
        $attrs = Get-StelcAttributesOrNull -Path $ExtendedPath
        if ($null -eq $attrs) {
            return [pscustomobject]@{ Status = "Missing" }
        }
        $confirmedNonDir = (($attrs -band [System.IO.FileAttributes]::Directory) -eq 0)
        if ($AllowDirectory) {
            Remove-StelcPathForce -Root $Root -Path $ExtendedPath
            return [pscustomobject]@{ Status = "Removed" }
        }
        if (Remove-StelcFileNonRecursive -Root $Root -Path $ExtendedPath -DisplayPath $label) {
            return [pscustomobject]@{ Status = "Removed" }
        }
        return [pscustomobject]@{ Status = "Missing" }
    } catch {
        $rmErr = $_
        if (Test-StelcPathMissingSafe -ExtendedPath $ExtendedPath) {
            return [pscustomobject]@{ Status = "Missing" }
        }
        if (-not (Test-StelcUninstallLockException -ErrorRecord $rmErr)) {
            throw $rmErr
        }
        if ($RenameOnLock -and $confirmedNonDir) {
            $tomb = New-StelcTombstonePath -ExtendedPath $ExtendedPath -DisplayPath $DisplayPath -Stamp $TombstoneStamp -PreserveExtension
            try {
                [System.IO.File]::Move($ExtendedPath, $tomb.ExtendedPath)
                if ($DeferredSet.Add($tomb.ExtendedPath)) { $DeferredFiles.Add($tomb.DisplayPath) }
                Write-Warning "File '$label' is in use; renamed to '$($tomb.DisplayPath)' for post-exit cleanup."
                return [pscustomobject]@{ Status = "Deferred" }
            } catch {
                $mvErr = $_
                if (Test-StelcPathMissingSafe -ExtendedPath $ExtendedPath) {
                    return [pscustomobject]@{ Status = "Missing" }
                }
                if (-not (Test-StelcUninstallLockException -ErrorRecord $mvErr)) {
                    throw $mvErr
                }
                if ($DeferredSet.Add($ExtendedPath)) { $DeferredFiles.Add($DisplayPath) }
                Write-Warning "Could not remove locked file '$label': $mvErr"
                return [pscustomobject]@{ Status = "Deferred" }
            }
        }
        if ($DeferredSet.Add($ExtendedPath)) { $DeferredFiles.Add($DisplayPath) }
        Write-Warning "Could not remove '$label': $rmErr"
        return [pscustomobject]@{ Status = "Deferred" }
    }
}

function Invoke-StelcTombstoneSweep {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [AllowEmptyCollection()][object[]]$ManifestTombstones = @(),
        [AllowEmptyCollection()][object[]]$ScanScopes = @(),
        [AllowEmptyCollection()][string[]]$OwnedFiles = @(),
        [AllowEmptyCollection()][string[]]$OwnedDirs = @(),
        [Parameter(Mandatory = $true)][AllowEmptyCollection()]$DeferredSet,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()]$DeferredFiles,
        [switch]$DetectStelcBinary
    )

    $stelcDeferred = $false
    foreach ($tb in $ManifestTombstones) {
        $allowDir = (-not $DetectStelcBinary) -and $tb.RelNorm.StartsWith("share\stelc\", [System.StringComparison]::OrdinalIgnoreCase)
        $res = Remove-StelcPathOrDefer `
            -Root $Root `
            -ExtendedPath $tb.Ext `
            -DisplayPath $tb.Full `
            -DeferredSet $DeferredSet `
            -DeferredFiles $DeferredFiles `
            -AllowDirectory:$allowDir
        if ($DetectStelcBinary -and
            ($res.Status -eq "Deferred" -or $res.Status -eq "AlreadyDeferred") -and
            (Test-StelcUninstallStelcBinaryRelPath -RelativePath $tb.RelNorm)) {
            $stelcDeferred = $true
        }
    }
    foreach ($scopeSpec in $ScanScopes) {
        try {
            foreach ($entryExt in @(Get-StelcDirectoryEntriesExtended -DirPath $scopeSpec.Dir)) {
                $leaf = [System.IO.Path]::GetFileName($entryExt)
                if (-not ($leaf.Length -ge 7 -and
                    $leaf.StartsWith('.', [System.StringComparison]::Ordinal) -and
                    $leaf.IndexOf('.old-', 1, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)) {
                    continue
                }
                $entryAttrs = Get-StelcAttributesOrNull -Path $entryExt
                if ($null -eq $entryAttrs) { continue }
                $isDir = (($entryAttrs -band [System.IO.FileAttributes]::Directory) -ne 0)
                if (-not (Test-StelcUninstallOwnedTombstoneItem -Name $leaf -IsDirectory $isDir -Scope $scopeSpec.Scope -OwnedFiles $OwnedFiles -OwnedDirs $OwnedDirs)) {
                    continue
                }
                $itemFull = Join-Path $scopeSpec.Dir $leaf
                $itemRelNorm = if ($scopeSpec.Scope -eq "bin") {
                    "bin\$leaf"
                } elseif ($scopeSpec.Scope -eq "share-stelc") {
                    "share\stelc\$leaf"
                } else {
                    $leaf
                }
                $allowDir = ($scopeSpec.Scope -eq "share-stelc")
                $res = Remove-StelcPathOrDefer `
                    -Root $Root `
                    -ExtendedPath $entryExt `
                    -DisplayPath $itemFull `
                    -DeferredSet $DeferredSet `
                    -DeferredFiles $DeferredFiles `
                    -AllowDirectory:$allowDir
                if ($DetectStelcBinary -and
                    ($res.Status -eq "Deferred" -or $res.Status -eq "AlreadyDeferred") -and
                    (Test-StelcUninstallStelcBinaryRelPath -RelativePath $itemRelNorm)) {
                    $stelcDeferred = $true
                }
            }
        } catch {
            $scanErr = $_
            if (-not (Test-StelcUninstallLockException -ErrorRecord $scanErr)) { throw $scanErr }
            $scanExt = Get-StelcNormalizedExtendedPath -Path $scopeSpec.Dir
            if (-not (Test-StelcPathMissingSafe -ExtendedPath $scanExt)) {
                if ($DeferredSet.Add($scanExt)) { $DeferredFiles.Add($scopeSpec.Dir) }
                if ($DetectStelcBinary) {
                    $stelcDeferred = $true
                    Write-Warning "Could not inspect '$($scopeSpec.Dir)' for running Stelc tombstones; deferring std-store cleanup: $scanErr"
                } else {
                    Write-Warning "Could not inspect '$($scopeSpec.Dir)' for tombstones: $scanErr"
                }
            }
        }
    }
    return $stelcDeferred
}

function Remove-StelcStdStoreDirectoryAtomic {
    <#
    .SYNOPSIS
        Removes an owned std-store directory all-or-nothing from its live path: renames
        it to a dot-prefixed sibling tombstone first so NTFS rejects the move if any
        descendant file handle is open, then deletes the tombstone. Reparse
        points and non-directories are removed directly without renaming.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$DirPath
    )

    Assert-StelcOwnedPathChainSafe -Root $Root -Path $DirPath
    $ext = Get-StelcNormalizedExtendedPath -Path $DirPath
    $attrs = Get-StelcAttributesOrNull -Path $ext
    if ($null -eq $attrs) {
        return [pscustomobject]@{ Removed = $true; DeferredPath = "" }
    }
    $isDir = (($attrs -band [System.IO.FileAttributes]::Directory) -ne 0)
    $isReparse = (($attrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
    if (-not $isDir -or $isReparse) {
        if (Remove-StelcDirectoryItem -Root $Root -DirPath $DirPath) {
            return [pscustomobject]@{ Removed = $true; DeferredPath = "" }
        }
        if (Test-StelcPathMissingSafe -ExtendedPath $ext) {
            return [pscustomobject]@{ Removed = $true; DeferredPath = "" }
        }
        return [pscustomobject]@{ Removed = $false; DeferredPath = $DirPath }
    }

    $tomb = New-StelcTombstonePath -ExtendedPath $ext -DisplayPath $DirPath

    try {
        [System.IO.Directory]::Move($ext, $tomb.ExtendedPath)
    } catch {
        $mvErr = $_
        if (Test-StelcPathMissingSafe -ExtendedPath $ext) {
            return [pscustomobject]@{ Removed = $true; DeferredPath = "" }
        }
        if (Test-StelcUninstallLockException -ErrorRecord $mvErr) {
            return [pscustomobject]@{ Removed = $false; DeferredPath = $DirPath }
        }
        throw $mvErr
    }

    try {
        Remove-StelcPathForce -Root $Root -Path $tomb.ExtendedPath
        return [pscustomobject]@{ Removed = $true; DeferredPath = "" }
    } catch {
        $rmErr = $_
        if (Test-StelcPathMissingSafe -ExtendedPath $tomb.ExtendedPath) {
            return [pscustomobject]@{ Removed = $true; DeferredPath = "" }
        }
        if (Test-StelcUninstallLockException -ErrorRecord $rmErr) {
            return [pscustomobject]@{ Removed = $false; DeferredPath = $tomb.DisplayPath }
        }
        throw $rmErr
    }
}

function New-StelcUninstallPlan {
    <#
    .SYNOPSIS
        Builds a single validated removal plan with explicit file, dir, slot,
        tombstone, current-pointer, and self roles before any mutation occurs.
        Consolidates entries strictly inside (or equal to, for slot tombstones)
        an owned std-store slot, rejects conflicting overlaps and ancestors that
        would bypass std-store or binary deferral, and refuses unexpected
        directories at expected file paths.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)]$Manifest,
        [AllowNull()][hashtable]$NormalizedEntries = $null
    )

    $rootNorm = Remove-StelcTrailingSeparators -Path ([System.IO.Path]::GetFullPath($Root))
    $currentPtrRel = "share\stelc\std-store.current"
    $manifestRel = ".stelc-install-manifest.json"
    $selfRel = "uninstall.ps1"

    $activeSlotName = ""
    $slotProp = $Manifest.PSObject.Properties['std_store_slot']
    if ($null -ne $slotProp) {
        if ($null -eq $slotProp.Value -or $slotProp.Value -isnot [string]) {
            throw "Refusing unsafe manifest std_store_slot entry: '$($slotProp.Value)'"
        }
        $activeSlotName = $slotProp.Value
    }
    $hasStdStoreSlot = ($activeSlotName.Length -gt 0)

    if ($null -ne $NormalizedEntries) {
        $rawFiles = if ($null -ne $NormalizedEntries['owned_files']) { @($NormalizedEntries['owned_files']) } else { @() }
        $rawDirs = if ($null -ne $NormalizedEntries['owned_dirs']) { @($NormalizedEntries['owned_dirs']) } else { @() }
        $rawTombs = if ($null -ne $NormalizedEntries['owned_tombstones']) { @($NormalizedEntries['owned_tombstones']) } else { @() }
    } else {
        $rawFiles = @(ConvertTo-StelcManifestEntries -Root $rootNorm -Manifest $Manifest -PropertyName "owned_files")
        $rawDirs = @(ConvertTo-StelcManifestEntries -Root $rootNorm -Manifest $Manifest -PropertyName "owned_dirs")
        $rawTombs = @(ConvertTo-StelcManifestEntries -Root $rootNorm -Manifest $Manifest -PropertyName "owned_tombstones")
    }

    $slots = New-Object System.Collections.Generic.List[object]
    $slotRelSet = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    $allDirRelSet = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    $allOwnedFileRels = New-Object System.Collections.Generic.List[string]
    $allOwnedDirRels = New-Object System.Collections.Generic.List[string]

    $addSlot = {
        param([string]$Raw, [string]$RelNorm, [string]$Full, [string]$Ext)
        if ($slotRelSet.Add($RelNorm)) {
            $slots.Add([pscustomobject]@{ Role = "Slot"; Raw = $Raw; Full = $Full; RelNorm = $RelNorm; Ext = $Ext })
        }
        if ($allDirRelSet.Add($RelNorm)) { $allOwnedDirRels.Add($RelNorm) }
    }

    if ($hasStdStoreSlot) {
        $slotRel = "share\stelc\$activeSlotName"
        $slotFull = Remove-StelcTrailingSeparators -Path ([System.IO.Path]::GetFullPath((Join-Path $rootNorm $slotRel)))
        & $addSlot $slotRel $slotRel $slotFull (ConvertTo-StelcExtendedPath -Path $slotFull)
    }
    foreach ($d in $rawDirs) {
        if ($d.RelNorm.Equals($currentPtrRel, [System.StringComparison]::OrdinalIgnoreCase) -or
            $d.RelNorm.Equals($manifestRel, [System.StringComparison]::OrdinalIgnoreCase) -or
            $d.RelNorm.Equals($selfRel, [System.StringComparison]::OrdinalIgnoreCase) -or
            (Test-StelcUninstallStelcBinaryRelPath -RelativePath $d.RelNorm)) {
            throw "Refusing conflicting manifest owned_dirs entry '$($d.Raw)': reserved file path."
        }
        if (Test-StelcUninstallStdStoreDirRelPath -RelativePath $d.RelNorm -ActiveSlotName $activeSlotName) {
            & $addSlot $d.Raw $d.RelNorm $d.Full $d.Ext
        } else {
            if ($allDirRelSet.Add($d.RelNorm)) { $allOwnedDirRels.Add($d.RelNorm) }
        }
    }
    foreach ($t in $rawTombs) {
        if (Test-StelcUninstallStdStoreDirRelPath -RelativePath $t.RelNorm -ActiveSlotName $activeSlotName) {
            & $addSlot $t.Raw $t.RelNorm $t.Full $t.Ext
        }
    }

    $slotPrefixes = New-Object System.Collections.Generic.List[string]
    foreach ($s in $slots) { $slotPrefixes.Add($s.RelNorm + '\') }
    $slotPrefixArr = @($slotPrefixes)

    $ownedCurrentPtr = $false
    $ownedUninstall = $null
    $fileRelSet = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($f in $rawFiles) {
        $allOwnedFileRels.Add($f.RelNorm)
        if ($f.RelNorm.Equals($currentPtrRel, [System.StringComparison]::OrdinalIgnoreCase)) {
            $ownedCurrentPtr = $true
        } elseif ($f.RelNorm.Equals($selfRel, [System.StringComparison]::OrdinalIgnoreCase)) {
            $ownedUninstall = [pscustomobject]@{ Role = "Self"; Raw = $f.Raw; Full = $f.Full; RelNorm = $f.RelNorm; Ext = $f.Ext }
        } elseif (-not $f.RelNorm.Equals($manifestRel, [System.StringComparison]::OrdinalIgnoreCase)) {
            [void]$fileRelSet.Add($f.RelNorm)
        }
    }
    foreach ($t in $rawTombs) {
        if ($t.RelNorm.Equals($currentPtrRel, [System.StringComparison]::OrdinalIgnoreCase)) {
            $ownedCurrentPtr = $true
        }
    }

    $manageCurrentPtr = ($ownedCurrentPtr -or $hasStdStoreSlot)
    $protectedTargets = New-Object System.Collections.Generic.List[string]
    foreach ($s in $slots) { $protectedTargets.Add($s.RelNorm) }
    $protectedTargets.Add($currentPtrRel)
    $protectedTargets.Add("bin\stelc.exe")
    $protectedTargets.Add($manifestRel)
    if ($null -ne $ownedUninstall) { $protectedTargets.Add($selfRel) }
    foreach ($f in $rawFiles) {
        if (Test-StelcUninstallStelcBinaryRelPath -RelativePath $f.RelNorm) { $protectedTargets.Add($f.RelNorm) }
    }
    foreach ($t in $rawTombs) {
        if (Test-StelcUninstallStelcBinaryRelPath -RelativePath $t.RelNorm) { $protectedTargets.Add($t.RelNorm) }
    }

    $allNonTombRels = New-Object System.Collections.Generic.List[string]
    foreach ($r in $allDirRelSet) { $allNonTombRels.Add($r) }
    foreach ($r in $allOwnedFileRels) { $allNonTombRels.Add($r) }
    $allRels = New-Object System.Collections.Generic.List[string]
    foreach ($r in $allNonTombRels) { $allRels.Add($r) }
    foreach ($t in $rawTombs) { $allRels.Add($t.RelNorm) }

    $dirs = New-Object System.Collections.Generic.List[object]
    foreach ($d in $rawDirs) {
        if ($slotRelSet.Contains($d.RelNorm)) { continue }
        if (Test-StelcRelPathInsideAny -RelativePath $d.RelNorm -Prefixes $slotPrefixArr) { continue }
        foreach ($target in $protectedTargets) {
            if (Test-StelcRelPathStrictAncestor -Ancestor $d.RelNorm -Descendant $target) {
                throw "Refusing conflicting manifest owned_dirs entry '$($d.Raw)': it is an ancestor of protected path '$target'."
            }
        }
        $dirs.Add([pscustomobject]@{ Role = "Dir"; Raw = $d.Raw; Full = $d.Full; RelNorm = $d.RelNorm; Ext = $d.Ext })
    }

    $files = New-Object System.Collections.Generic.List[object]
    foreach ($f in $rawFiles) {
        if ($allDirRelSet.Contains($f.RelNorm)) {
            throw "Refusing conflicting manifest owned_files entry '$($f.Raw)': also declared as a directory."
        }
        foreach ($other in $allRels) {
            if (Test-StelcRelPathStrictAncestor -Ancestor $f.RelNorm -Descendant $other) {
                throw "Refusing conflicting manifest owned_files entry '$($f.Raw)': overlaps nested path '$other'."
            }
        }
        if ($f.RelNorm.Equals($manifestRel, [System.StringComparison]::OrdinalIgnoreCase) -or
            $f.RelNorm.Equals($selfRel, [System.StringComparison]::OrdinalIgnoreCase) -or
            $f.RelNorm.Equals($currentPtrRel, [System.StringComparison]::OrdinalIgnoreCase)) {
            continue
        }
        if (Test-StelcRelPathInsideAny -RelativePath $f.RelNorm -Prefixes $slotPrefixArr) { continue }
        $files.Add([pscustomobject]@{ Role = "File"; Raw = $f.Raw; Full = $f.Full; RelNorm = $f.RelNorm; Ext = $f.Ext })
    }

    $binTombstones = New-Object System.Collections.Generic.List[object]
    $otherTombstones = New-Object System.Collections.Generic.List[object]
    foreach ($t in $rawTombs) {
        if ($t.RelNorm.Equals($selfRel, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing conflicting manifest owned_tombstones entry '$($t.Raw)': reserved file path."
        }
        if ($t.RelNorm.Equals($manifestRel, [System.StringComparison]::OrdinalIgnoreCase) -or
            $t.RelNorm.Equals($currentPtrRel, [System.StringComparison]::OrdinalIgnoreCase) -or
            $slotRelSet.Contains($t.RelNorm)) {
            continue
        }
        if (Test-StelcRelPathInsideAny -RelativePath $t.RelNorm -Prefixes $slotPrefixArr) { continue }
        foreach ($target in $protectedTargets) {
            if (Test-StelcRelPathStrictAncestor -Ancestor $t.RelNorm -Descendant $target) {
                throw "Refusing conflicting manifest owned_tombstones entry '$($t.Raw)': it is an ancestor of protected path '$target'."
            }
        }
        foreach ($live in $allNonTombRels) {
            if (Test-StelcRelPathStrictAncestor -Ancestor $t.RelNorm -Descendant $live) {
                throw "Refusing conflicting manifest owned_tombstones entry '$($t.Raw)': it is an ancestor of owned path '$live'."
            }
        }
        if ($allDirRelSet.Contains($t.RelNorm)) {
            if (-not $t.RelNorm.StartsWith("share\stelc\", [System.StringComparison]::OrdinalIgnoreCase)) {
                throw "Refusing conflicting manifest owned_tombstones entry '$($t.Raw)': also declared as a directory."
            }
            continue
        }
        if ($fileRelSet.Contains($t.RelNorm)) { continue }
        $tObj = [pscustomobject]@{ Role = "Tombstone"; Raw = $t.Raw; Full = $t.Full; RelNorm = $t.RelNorm; Ext = $t.Ext }
        if ($t.RelNorm.StartsWith("bin\", [System.StringComparison]::OrdinalIgnoreCase)) {
            $binTombstones.Add($tObj)
        } else {
            $otherTombstones.Add($tObj)
        }
    }

    # Verify expected file-role entries are not non-reparse directories before mutating PATH.
    foreach ($f in $files) {
        Assert-StelcExpectedFileKind -ExtendedPath $f.Ext -DisplayPath $f.Raw
    }
    if ($null -ne $ownedUninstall) {
        Assert-StelcExpectedFileKind -ExtendedPath $ownedUninstall.Ext -DisplayPath $ownedUninstall.Raw
    }
    if ($manageCurrentPtr) {
        $ptrFull = Join-Path $rootNorm $currentPtrRel
        Assert-StelcExpectedFileKind -ExtendedPath (Get-StelcNormalizedExtendedPath -Path $ptrFull) -DisplayPath $currentPtrRel
    }
    foreach ($bt in $binTombstones) {
        Assert-StelcExpectedFileKind -ExtendedPath $bt.Ext -DisplayPath $bt.Raw
    }
    foreach ($ot in $otherTombstones) {
        if (-not $ot.RelNorm.StartsWith("share\stelc\", [System.StringComparison]::OrdinalIgnoreCase)) {
            Assert-StelcExpectedFileKind -ExtendedPath $ot.Ext -DisplayPath $ot.Raw
        }
    }

    return [pscustomobject]@{
        ManageCurrentPtr = $manageCurrentPtr
        OwnedUninstall   = $ownedUninstall
        Files            = $files.ToArray()
        Slots            = $slots.ToArray()
        Dirs             = $dirs.ToArray()
        BinTombstones    = $binTombstones.ToArray()
        OtherTombstones  = $otherTombstones.ToArray()
        OwnedFileRels    = $allOwnedFileRels.ToArray()
        OwnedDirRels     = $allOwnedDirRels.ToArray()
    }
}

function Remove-StelcUserPathRegistry {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$EntriesToRemove,
        [string]$RegistrySubKey = "Environment"
    )

    $subKey = if ([string]::IsNullOrWhiteSpace($RegistrySubKey)) { "Environment" } else { $RegistrySubKey }
    $readRights = [System.Security.AccessControl.RegistryRights]::QueryValues
    $writeRights = [System.Security.AccessControl.RegistryRights]::QueryValues -bor [System.Security.AccessControl.RegistryRights]::SetValue
    $readKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($subKey, [Microsoft.Win32.RegistryKeyPermissionCheck]::Default, $readRights)
    if ($null -eq $readKey) {
        return [pscustomobject]@{ Changed = $false; NewValue = "" }
    }
    $res = $null
    try {
        $peekRaw = [string]$readKey.GetValue(
            "Path",
            "",
            [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames
        )
        $peekRes = Remove-StelcUserPathEntry -RawPath $peekRaw -EntriesToRemove $EntriesToRemove
        if (-not $peekRes.Changed) {
            $res = $peekRes
        }
    } finally {
        $readKey.Dispose()
    }

    if ($null -eq $res) {
        $envKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($subKey, [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree, $writeRights)
        if ($null -eq $envKey) {
            return [pscustomobject]@{ Changed = $false; NewValue = "" }
        }
        try {
            $rawPath = [string]$envKey.GetValue(
                "Path",
                "",
                [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames
            )
            $res = Remove-StelcUserPathEntry -RawPath $rawPath -EntriesToRemove $EntriesToRemove
            if ($res.Changed) {
                $envKey.SetValue("Path", $res.NewValue, [Microsoft.Win32.RegistryValueKind]::ExpandString)
                if ($subKey.Equals("Environment", [System.StringComparison]::OrdinalIgnoreCase)) {
                    Send-StelcUninstallSettingChange
                }
            }
        } finally {
            $envKey.Dispose()
        }
    }

    if ($subKey.Equals("Environment", [System.StringComparison]::OrdinalIgnoreCase)) {
        $procRes = Remove-StelcUserPathEntry -RawPath $env:Path -EntriesToRemove $EntriesToRemove
        if ($procRes.Changed) {
            $env:Path = $procRes.NewValue
        }
    }

    return $res
}

function Remove-StelcDirIfEmpty {
    param([Parameter(Mandatory = $true)][string]$DirPath)
    if (-not (Test-Path -LiteralPath $DirPath)) { return $false }
    $remaining = @(Get-ChildItem -LiteralPath $DirPath -Force -ErrorAction SilentlyContinue)
    if ($remaining.Count -eq 0) {
        try {
            Remove-Item -LiteralPath $DirPath -Force -ErrorAction Stop
            return $true
        } catch {
            # May be current working directory of caller; non-fatal.
            return $false
        }
    }
    return $false
}

function Invoke-StelcUninstall {
    param(
        [string]$InstallRoot = "",
        [switch]$NoPathUpdate,
        [switch]$PurgeCache,
        [string]$EnvRegistrySubKey = "Environment"
    )

    $defaultRoot = if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        Join-Path $env:LOCALAPPDATA "Programs\Stelc"
    } else {
        Join-Path ([System.Environment]::GetFolderPath("LocalApplicationData")) "Programs\Stelc"
    }

    $defaultRootFull = $null
    $resolvedRoot = ""
    if (-not [string]::IsNullOrWhiteSpace($InstallRoot)) {
        $resolvedRoot = Resolve-StelcUninstallFileSystemPath -Path $InstallRoot -ParameterName "InstallRoot"
    } elseif ($PSScriptRoot -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot ".stelc-install-manifest.json"))) {
        $resolvedRoot = [System.IO.Path]::GetFullPath($PSScriptRoot)
    } elseif ($PSScriptRoot -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot "bin\stelc.exe"))) {
        throw "Refusing to uninstall: '$PSScriptRoot' looks like an unpacked portable archive (contains bin\stelc.exe without .stelc-install-manifest.json). Delete the portable folder manually, or pass -InstallRoot explicitly to target an installed Stelc root."
    } else {
        $resolvedRoot = Resolve-StelcUninstallFileSystemPath -Path $defaultRoot -ParameterName "InstallRoot"
        $defaultRootFull = Remove-StelcTrailingSeparators -Path $resolvedRoot
    }
    if ($null -eq $defaultRootFull) {
        try {
            $defaultRootFull = Remove-StelcTrailingSeparators -Path (Resolve-StelcUninstallFileSystemPath -Path $defaultRoot -ParameterName "InstallRoot")
        } catch {
            $defaultRootFull = $null
        }
    }
    $resolvedRoot = Remove-StelcTrailingSeparators -Path $resolvedRoot
    Assert-StelcSupportedInstallRoot -Root $resolvedRoot

    $manifestPath = Join-Path $resolvedRoot ".stelc-install-manifest.json"
    $manifestExt = Get-StelcNormalizedExtendedPath -Path $manifestPath
    $manifestAttrs = Get-StelcAttributesOrNull -Path $manifestExt
    if ($null -eq $manifestAttrs) {
        throw "Refusing to uninstall: ownership manifest not found at '$manifestPath'."
    }
    if (($manifestAttrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Refusing to uninstall: ownership manifest '$manifestPath' is a reparse point (junction or symlink), which is not supported."
    }
    if (($manifestAttrs -band [System.IO.FileAttributes]::Directory) -ne 0) {
        throw "Refusing to uninstall: ownership manifest '$manifestPath' is a directory, not a file."
    }

    $manifestRaw = [System.IO.File]::ReadAllText($manifestExt)
    $manifest = $null
    if ($PSVersionTable.PSVersion.Major -ge 7) {
        $manifest = ConvertFrom-Json -InputObject $manifestRaw -NoEnumerate
    } else {
        $manifest = ConvertFrom-Json -InputObject $manifestRaw
    }
    if ($null -eq $manifest -or $manifest -isnot [System.Management.Automation.PSCustomObject]) {
        throw "Refusing to uninstall: ownership manifest at '$manifestPath' is empty or not a JSON object."
    }
    $productProp = $manifest.PSObject.Properties['product']
    $productVal = $null
    if ($null -ne $productProp) { $productVal = $productProp.Value }
    if ($productVal -isnot [string] -or $productVal -ne "stelc") {
        throw "Refusing to uninstall: unexpected manifest product '$productVal'."
    }

    # Preflight bin, share\stelc, every manifest-owned destination ancestor, and build the
    # full validated removal plan BEFORE mutating user PATH or deleting any file or directory.
    $normalizedEntries = Assert-StelcManifestDestinationsSafe -Root $resolvedRoot -Manifest $manifest -ReturnEntries
    $plan = New-StelcUninstallPlan -Root $resolvedRoot -Manifest $manifest -NormalizedEntries $normalizedEntries

    $binDir = Join-Path $resolvedRoot "bin"
    $shareStelcDir = Join-Path $resolvedRoot "share\stelc"
    $currentPtrRel = "share\stelc\std-store.current"
    $currentPtrPath = Join-Path $resolvedRoot $currentPtrRel
    $currentPtrExt = Get-StelcNormalizedExtendedPath -Path $currentPtrPath

    # 1. Remove HKCU\Environment\Path entry (preserving REG_EXPAND_SZ) BEFORE deleting any
    #    installed files, uninstall.ps1, or the ownership manifest so a failed registry write
    #    leaves the install intact and cleanly retryable once permissions are restored.
    $pathCandidates = New-Object System.Collections.Generic.List[string]
    if ($null -ne $manifest.PSObject.Properties['path_entry'] -and $manifest.path_entry) {
        $pathCandidates.Add([string]$manifest.path_entry)
    }
    $pathCandidates.Add($binDir)
    if ($null -ne $defaultRootFull -and $resolvedRoot.Equals($defaultRootFull, [System.StringComparison]::OrdinalIgnoreCase)) {
        $pathCandidates.Add("%LOCALAPPDATA%\Programs\Stelc\bin")
    }

    $pathChanged = $false
    if (Test-StelcShouldRemoveUserPath -Manifest $manifest -NoPathUpdate:$NoPathUpdate) {
        $pRes = Remove-StelcUserPathRegistry -EntriesToRemove @($pathCandidates) -RegistrySubKey $EnvRegistrySubKey
        $pathChanged = [bool]$pRes.Changed
        if ($pathChanged) {
            $isEnvSubKey = ([string]::IsNullOrWhiteSpace($EnvRegistrySubKey) -or $EnvRegistrySubKey.Equals("Environment", [System.StringComparison]::OrdinalIgnoreCase))
            if ($isEnvSubKey) {
                Write-Host "Removed Stelc bin entry from user PATH (REG_EXPAND_SZ preserved) and broadcast WM_SETTINGCHANGE."
            } else {
                Write-Host "Removed Stelc bin entry from user PATH (REG_EXPAND_SZ preserved)."
            }
        }
    } elseif ($NoPathUpdate) {
        Write-Host "Skipped user PATH update (-NoPathUpdate)."
    } else {
        Write-Host "Skipped user PATH removal (manifest records path_updated=false; pre-existing PATH entry preserved)."
    }

    $removedFiles = New-Object System.Collections.Generic.List[string]
    $deferredFiles = New-Object System.Collections.Generic.List[string]
    $deferredSet = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    $stelcBinaryDeferred = $false
    $ts = New-StelcTombstoneStamp

    # 2. Remove manifest-owned files non-recursively (uninstall.ps1, std-store.current, and
    #    files inside owned std-store slots are separated into their own plan roles).
    foreach ($pf in @($plan.Files)) {
        $renameOnLock = -not (Test-StelcUninstallStelcBinaryTombstoneRelPath -RelativePath $pf.RelNorm)
        $res = Remove-StelcPathOrDefer `
            -Root $resolvedRoot `
            -ExtendedPath $pf.Ext `
            -DisplayPath $pf.Full `
            -DeferredSet $deferredSet `
            -DeferredFiles $deferredFiles `
            -RenameOnLock:$renameOnLock `
            -TombstoneStamp $ts `
            -WarnLabel $pf.Raw
        if ($res.Status -eq "Removed") {
            $removedFiles.Add($pf.Raw)
        } elseif (($res.Status -eq "Deferred" -or $res.Status -eq "AlreadyDeferred") -and
            (Test-StelcUninstallStelcBinaryRelPath -RelativePath $pf.RelNorm)) {
            $stelcBinaryDeferred = $true
        }
    }

    # 3. Clean up unlocked installer-owned bin\ tombstones BEFORE touching std-store.current
    #    or std-store slots, so a rerun while a previously renamed bin\.stelc.old-*.exe is
    #    still running preserves the active std-store until that process exits.
    if (Invoke-StelcTombstoneSweep `
        -Root $resolvedRoot `
        -ManifestTombstones @($plan.BinTombstones) `
        -ScanScopes @(@{ Dir = $binDir; Scope = "bin" }) `
        -OwnedFiles @($plan.OwnedFileRels) `
        -OwnedDirs @($plan.OwnedDirRels) `
        -DeferredSet $deferredSet `
        -DeferredFiles $deferredFiles `
        -DetectStelcBinary) {
        $stelcBinaryDeferred = $true
    }

    # Remove or defer share\stelc\std-store.current once Stelc executable status is known.
    if ($plan.ManageCurrentPtr) {
        if ($stelcBinaryDeferred) {
            try {
                $ptrAttrs = Get-StelcAttributesOrNull -Path $currentPtrExt
                if ($null -ne $ptrAttrs) {
                    if ($deferredSet.Add($currentPtrExt)) { $deferredFiles.Add($currentPtrPath) }
                    Write-Warning "Deferred removal of '$currentPtrRel' because a Stelc executable is still in use. Close running stelc processes and re-run uninstall.ps1 to finish cleanup."
                }
            } catch {
                $ptrErr = $_
                if (-not (Test-StelcUninstallLockException -ErrorRecord $ptrErr)) { throw $ptrErr }
                if ($deferredSet.Add($currentPtrExt)) { $deferredFiles.Add($currentPtrPath) }
                Write-Warning "Could not inspect '$currentPtrPath': $ptrErr"
            }
        } else {
            $ptrRes = Remove-StelcPathOrDefer `
                -Root $resolvedRoot `
                -ExtendedPath $currentPtrExt `
                -DisplayPath $currentPtrPath `
                -DeferredSet $deferredSet `
                -DeferredFiles $deferredFiles
            if ($ptrRes.Status -eq "Removed") {
                $removedFiles.Add($currentPtrRel)
            }
        }
    }

    # 4. Remove ONLY manifest-owned directories (never blindly sweeping unrelated share\stelc\std-store*
    #    directories absent from the manifest). Defer owned std-store slots while a Stelc executable is
    #    still deferred, and remove unlocked std-store slots all-or-nothing from their live path via
    #    rename-to-tombstone so an open descendant file or mapping handle blocks the rename instead of
    #    leaving the slot partially deleted; once handles are closed, the live path is still removed
    #    all-or-nothing via the tombstone rename.
    foreach ($pd in (@($plan.Slots) + @($plan.Dirs))) {
        $isSlot = ($pd.Role -eq "Slot")
        try {
            $dirAttrs = Get-StelcAttributesOrNull -Path $pd.Ext
        } catch {
            $dirErr = $_
            if (-not (Test-StelcUninstallLockException -ErrorRecord $dirErr)) { throw $dirErr }
            if ($deferredSet.Add($pd.Ext)) { $deferredFiles.Add($pd.Full) }
            Write-Warning "Could not inspect directory '$($pd.Raw)': $dirErr"
            continue
        }
        if ($null -eq $dirAttrs) { continue }
        if ($isSlot -and $stelcBinaryDeferred) {
            if ($deferredSet.Add($pd.Ext)) { $deferredFiles.Add($pd.Full) }
            Write-Warning "Deferred removal of directory '$($pd.Raw)' because a Stelc executable is still in use. Close running stelc processes and re-run uninstall.ps1 to finish cleanup."
            continue
        }
        if ($isSlot) {
            $rmRes = Remove-StelcStdStoreDirectoryAtomic -Root $resolvedRoot -DirPath $pd.Full
            if ($rmRes.Removed) {
                $removedFiles.Add($pd.Raw)
            } else {
                $defPath = $rmRes.DeferredPath
                $defKey = ConvertTo-StelcExtendedPath -Path $defPath
                if ($deferredSet.Add($defKey)) { $deferredFiles.Add($defPath) }
                $defSuffix = if (-not $defPath.Equals($pd.Full, [System.StringComparison]::OrdinalIgnoreCase)) { " (moved to '$defPath')" } else { "" }
                Write-Warning "Directory '$($pd.Raw)'$defSuffix is locked by a running process (e.g. mapped std-store pack). Close running stelc processes and re-run uninstall.ps1 to finish cleanup."
            }
        } elseif (Remove-StelcDirectoryItem -Root $resolvedRoot -DirPath $pd.Full) {
            $removedFiles.Add($pd.Raw)
        } elseif (-not (Test-StelcPathMissingSafe -ExtendedPath $pd.Ext)) {
            if ($deferredSet.Add($pd.Ext)) { $deferredFiles.Add($pd.Full) }
            Write-Warning "Directory '$($pd.Raw)' is locked by a running process (e.g. mapped std-store pack). Close running stelc processes and re-run uninstall.ps1 to finish cleanup."
        }
    }

    # 5. Clean up remaining unlocked installer-owned tombstones outside bin\ (never arbitrary
    #    user files/dirs such as '.notes.old-draft\'); remove the manifest and uninstall.ps1
    #    ONLY when no items were deferred. Rename the manifest aside before removing uninstall.ps1
    #    so a locked manifest preserves uninstall.ps1 and a failed uninstall.ps1 removal can move
    #    the manifest back without delete-pending collisions.
    [void](Invoke-StelcTombstoneSweep `
        -Root $resolvedRoot `
        -ManifestTombstones @($plan.OtherTombstones) `
        -ScanScopes @(
            @{ Dir = $shareStelcDir; Scope = "share-stelc" },
            @{ Dir = $resolvedRoot; Scope = "root" }
        ) `
        -OwnedFiles @($plan.OwnedFileRels) `
        -OwnedDirs @($plan.OwnedDirRels) `
        -DeferredSet $deferredSet `
        -DeferredFiles $deferredFiles)

    $manifestBackup = $null
    $manifestBackupLeft = $false
    if ($deferredFiles.Count -eq 0) {
        if ($null -eq $plan.OwnedUninstall) {
            [void](Remove-StelcPathOrDefer `
                -Root $resolvedRoot `
                -ExtendedPath $manifestExt `
                -DisplayPath $manifestPath `
                -DeferredSet $deferredSet `
                -DeferredFiles $deferredFiles)
        } else {
            $manifestMoved = $false
            $manifestBackup = New-StelcTombstonePath -ExtendedPath $manifestExt -DisplayPath $manifestPath -Stamp $ts -PreserveExtension
            try {
                Assert-StelcOwnedPathChainSafe -Root $resolvedRoot -Path $manifestExt
                $curManifestAttrs = Get-StelcAttributesOrNull -Path $manifestExt
                if ($null -ne $curManifestAttrs) {
                    if (($curManifestAttrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                        throw "Refusing to uninstall: ownership manifest '$manifestPath' is a reparse point (junction or symlink), which is not supported."
                    }
                    Assert-StelcPathNotUnexpectedDirectory -Attributes $curManifestAttrs -DisplayPath $manifestPath
                    [System.IO.File]::Move($manifestExt, $manifestBackup.ExtendedPath)
                    $manifestMoved = $true
                }
            } catch {
                $mErr = $_
                if (Test-StelcPathMissingSafe -ExtendedPath $manifestExt) {
                    $manifestMoved = $false
                } elseif (Test-StelcUninstallLockException -ErrorRecord $mErr) {
                    if ($deferredSet.Add($manifestExt)) { $deferredFiles.Add($manifestPath) }
                    Write-Warning "Could not remove '$manifestPath': $mErr"
                } else {
                    throw $mErr
                }
            }

            if ($deferredFiles.Count -eq 0) {
                $un = $plan.OwnedUninstall
                try {
                    if (Remove-StelcFileNonRecursive -Root $resolvedRoot -Path $un.Ext -DisplayPath $un.Raw) {
                        $removedFiles.Add($un.Raw)
                    }
                } catch {
                    $unErr = $_
                    if (-not (Test-StelcPathMissingSafe -ExtendedPath $un.Ext)) {
                        $restoreErr = $null
                        if ($manifestMoved) {
                            try {
                                [System.IO.File]::Move($manifestBackup.ExtendedPath, $manifestExt)
                                $manifestMoved = $false
                            } catch {
                                $restoreErr = $_
                            }
                        }
                        if ($null -ne $restoreErr) {
                            throw "Could not remove '$($un.Raw)' ($($unErr.Exception.Message)) and failed to restore ownership manifest '$manifestPath' ($($restoreErr.Exception.Message)). Manifest backup may remain at '$($manifestBackup.DisplayPath)'."
                        }
                        if (-not (Test-StelcUninstallLockException -ErrorRecord $unErr)) {
                            throw $unErr
                        }
                        if ($deferredSet.Add($un.Ext)) { $deferredFiles.Add($un.Full) }
                        Write-Warning "Could not remove '$($un.Raw)': $unErr"
                    }
                }
            }

            if ($deferredFiles.Count -eq 0 -and $manifestMoved) {
                try {
                    [void](Remove-StelcFileNonRecursive -Root $resolvedRoot -Path $manifestBackup.ExtendedPath -DisplayPath $manifestBackup.DisplayPath)
                    $manifestMoved = $false
                } catch {
                    $mbErr = $_
                    if (Test-StelcPathMissingSafe -ExtendedPath $manifestBackup.ExtendedPath) {
                        $manifestMoved = $false
                    } elseif (Test-StelcUninstallLockException -ErrorRecord $mbErr) {
                        $manifestBackupLeft = $true
                        if ($deferredSet.Add($manifestBackup.ExtendedPath)) { $deferredFiles.Add($manifestBackup.DisplayPath) }
                        Write-Warning "Removed '$($plan.OwnedUninstall.Raw)', but could not remove manifest backup '$($manifestBackup.DisplayPath)': $mbErr"
                    } else {
                        throw $mbErr
                    }
                }
            }
        }
    }

    # 6. Prune empty owned parent directories (never delete user-added files!)
    [void](Remove-StelcDirIfEmpty $binDir)
    [void](Remove-StelcDirIfEmpty $shareStelcDir)
    [void](Remove-StelcDirIfEmpty (Join-Path $resolvedRoot "share"))
    $rootRemoved = Remove-StelcDirIfEmpty $resolvedRoot

    # 7. User cache/data preservation (%LOCALAPPDATA%\stelc kept unless -PurgeCache)
    $cacheDir = if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        Join-Path $env:LOCALAPPDATA "stelc"
    } else {
        Join-Path ([System.Environment]::GetFolderPath("LocalApplicationData")) "stelc"
    }
    $cachePurged = $false
    if ($PurgeCache) {
        if (Test-Path -LiteralPath $cacheDir) {
            Remove-Item -LiteralPath $cacheDir -Recurse -Force
            $cachePurged = $true
            Write-Host "Purged Stelc cache/data directory: $cacheDir"
        } else {
            Write-Host "No Stelc cache/data directory found at: $cacheDir"
        }
    } else {
        Write-Host "Preserved user caches/keys in '$cacheDir' (pass -PurgeCache to remove)."
    }

    if ($rootRemoved) {
        Write-Host "Stelc uninstalled cleanly from: $resolvedRoot"
    } elseif ($manifestBackupLeft) {
        Write-Host "Partially uninstalled Stelc from: $resolvedRoot (removed uninstall.ps1, but could not remove manifest backup '$($manifestBackup.DisplayPath)'; remove it manually once unlocked)."
    } elseif ($deferredFiles.Count -gt 0) {
        Write-Host "Partially uninstalled Stelc from: $resolvedRoot ($($deferredFiles.Count) locked item(s) deferred; kept uninstall.ps1 and .stelc-install-manifest.json; close running stelc processes and re-run uninstall.ps1 to finish cleanup)."
    } else {
        $remainingEntries = @(Get-ChildItem -LiteralPath $resolvedRoot -Force -ErrorAction SilentlyContinue)
        if ($remainingEntries.Count -gt 0) {
            Write-Host "Removed Stelc-owned files from: $resolvedRoot (preserved non-owned user files)."
        } else {
            Write-Host "Removed Stelc-owned files from: $resolvedRoot (directory could not be removed; it may be in use as a working directory)."
        }
    }

    return [pscustomobject]@{
        InstallRoot   = $resolvedRoot
        RemovedCount  = $removedFiles.Count
        DeferredCount = $deferredFiles.Count
        RootRemoved   = $rootRemoved
        PathChanged   = $pathChanged
        CachePurged   = $cachePurged
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    [void](Invoke-StelcUninstall `
        -InstallRoot $InstallRoot `
        -NoPathUpdate:$NoPathUpdate `
        -PurgeCache:$PurgeCache `
        -EnvRegistrySubKey $EnvRegistrySubKey)
}
