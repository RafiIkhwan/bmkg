param(
    [Parameter(Mandatory=$true)][string]$Apk,
    [Parameter(Mandatory=$true)][string]$Version,
    [Parameter(Mandatory=$true)][string]$BuildNumber,
    [Parameter(Mandatory=$true)][string]$DownloadUrl,
    [Parameter(Mandatory=$true)][string]$ChangelogPath,
    [Parameter(Mandatory=$true)][string]$OutputPrefix
)
& node.exe "$PSScriptRoot/prepare-release-manifest.mjs" $Apk $Version $BuildNumber $DownloadUrl $ChangelogPath $OutputPrefix
exit $LASTEXITCODE
