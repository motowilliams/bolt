#!/bin/sh
# Bolt installer for curl and wget users.
#
#   curl -fsSL https://bolt.motowilliams.com | sh
#
# Bolt is a PowerShell tool, so this script only checks that PowerShell 7 (pwsh)
# is installed and then runs the PowerShell installer (Download.ps1) through it.
#
# Environment variables:
#   BOLT_INSTALL_URL  Where the PowerShell installer is fetched from. Defaults
#                     to https://bolt.motowilliams.com, which serves Download.ps1
#                     to PowerShell clients. The raw GitHub URL also works:
#                     https://raw.githubusercontent.com/motowilliams/bolt/main/Download.ps1
#   BOLT_TTY          Terminal device used for the installer's prompts when
#                     stdin is a pipe. Defaults to /dev/tty. Mainly for tests.

set -eu

BOLT_INSTALL_URL="${BOLT_INSTALL_URL:-https://bolt.motowilliams.com}"
BOLT_TTY="${BOLT_TTY:-/dev/tty}"
export BOLT_INSTALL_URL

if ! command -v pwsh >/dev/null 2>&1; then
    {
        echo "Bolt requires PowerShell 7+ (pwsh), which was not found."
        echo "Install PowerShell, then run this command again:"
        echo "  https://learn.microsoft.com/powershell/scripting/install/installing-powershell"
    } >&2
    exit 1
fi

# The PowerShell installer asks which release to install. Under `curl | sh`,
# stdin is the pipe, so reconnect it to the terminal when there is one.
# The single quotes are deliberate: PowerShell expands $env:BOLT_INSTALL_URL, not sh.
# shellcheck disable=SC2016
if [ -t 0 ]; then
    exec pwsh -NoProfile -Command 'irm $env:BOLT_INSTALL_URL | iex'
fi

# shellcheck disable=SC2016
if ( : < "$BOLT_TTY" ) 2>/dev/null; then
    exec pwsh -NoProfile -Command 'irm $env:BOLT_INSTALL_URL | iex' < "$BOLT_TTY"
fi

{
    echo "The Bolt installer asks which release to install, but there is no terminal to ask on."
    echo "Download and run it from an interactive terminal instead:"
    echo "  pwsh -Command \"irm $BOLT_INSTALL_URL | iex\""
} >&2
exit 1
