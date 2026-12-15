#!/bin/sh
# Bolt installer for curl and wget users.
#
#   curl -fsSL https://bolt.motowilliams.com | sh
#
# Bolt is a PowerShell tool, so this script only checks that PowerShell 7 (pwsh)
# is installed and then runs the PowerShell installer (install.ps1) through it.
# The installer puts bolt.ps1 from the latest stable release in the current
# directory and asks two questions: save the settings schema (yes by default) and create
# a .build directory with a sample task (no by default). When a terminal can be opened,
# pwsh reads the answers from it. With no terminal, or with CI or BOLT_INSTALL_DEFAULTS=1
# set, it takes those defaults without asking.
#
# Environment variables:
#   BOLT_INSTALL_URL  Where the PowerShell installer is fetched from. Defaults
#                     to https://bolt.motowilliams.com, which serves install.ps1
#                     to PowerShell clients. The raw GitHub URL also works:
#                     https://raw.githubusercontent.com/motowilliams/bolt/main/install.ps1
#   BOLT_INSTALL_DEFAULTS  Set to 1 to take the defaults without asking. A non-empty CI
#                     does the same.

set -eu

BOLT_INSTALL_URL="${BOLT_INSTALL_URL:-https://bolt.motowilliams.com}"
export BOLT_INSTALL_URL

if ! command -v pwsh >/dev/null 2>&1; then
    {
        echo "Bolt requires PowerShell 7+ (pwsh), which was not found."
        echo "Install PowerShell, then run this command again:"
        echo "  https://learn.microsoft.com/powershell/scripting/install/installing-powershell"
    } >&2
    exit 1
fi

# Under `curl ... | sh` the input of this script is the pipe from curl, so pwsh could not
# read the answers to its questions. When a terminal can be opened, pwsh reads from it, as
# on Windows. With no terminal, the input stays as it is and the installer takes its
# defaults. A terminal with nobody on it (docker run -t) would make pwsh wait forever, so a
# non-empty CI or BOLT_INSTALL_DEFAULTS=1 also keeps the input as it is, and install.ps1
# then takes the defaults without asking.
if [ -z "${CI:-}" ] && [ "${BOLT_INSTALL_DEFAULTS:-}" != "1" ] && (: </dev/tty) 2>/dev/null; then
    # The single quotes here and in the exec below are deliberate: PowerShell expands
    # $env:BOLT_INSTALL_URL, not sh.
    # shellcheck disable=SC2016
    exec pwsh -NoProfile -Command 'irm $env:BOLT_INSTALL_URL | iex' </dev/tty
fi
# shellcheck disable=SC2016
exec pwsh -NoProfile -Command 'irm $env:BOLT_INSTALL_URL | iex'
