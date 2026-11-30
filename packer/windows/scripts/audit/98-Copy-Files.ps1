# Root of the install media (CD-ROM) this script runs from: <root>\scripts\audit
$MediaRoot = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
Copy-Item -Recurse -Force (Join-Path -Path $MediaRoot -ChildPath "scripts\oobe") (Join-Path -Path $env:systemdrive -ChildPath "scripts")
Copy-Item -Force (Join-Path -Path $MediaRoot -ChildPath "Run-Scripts.ps1") (Join-Path -Path $env:systemdrive -ChildPath "Run-Scripts.ps1")
Copy-Item -Force (Join-Path -Path $MediaRoot -ChildPath "OOBEunattend.xml") (Join-Path -Path $env:systemdrive -ChildPath "Unattend.xml")