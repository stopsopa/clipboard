# Keeps the Accessibility permission of Clipboard alive when two copies of it are on this mac.
#
# macOS ties the permission to the bundle id and the signature. dist/Clipboard.app is signed with
# the certificate of the developer, but a release from GitHub in /Applications is signed ad-hoc.
# Both have the same bundle id, so to macOS they are two apps fighting for one permission, and it
# has to be granted again and again. The permission can't be granted from a terminal (macOS
# forbids it), but with the same signature on both copies granting it once is enough.
#
# What it does:
#   1. compares the signature of the installed copy with the one of dist/Clipboard.app
#   2. different: signs the installed copy with the certificate dist/ is signed with
#   3. removes the old permission, which belonged to the other signature
# When the signatures match already it does nothing. That matters for "xx run": removing the
# permission at every run would mean granting it at every run.
#
# Quit Clipboard before and start it after, "xx run" and "xx permissions" do that.
#
# Usage, from any directory, after scripts/build-app.sh:
#   /bin/bash scripts/fix-permissions.sh           # only when the signatures differ
#   /bin/bash scripts/fix-permissions.sh --reset   # removes the permission in any case, for an
#                                                  # entry in System Settings which has no effect
#   SIGN_IDENTITY="<name or hash>" /bin/bash scripts/fix-permissions.sh
#   INSTALLED_APP="<path>" /bin/bash scripts/fix-permissions.sh   # default: /Applications/Clipboard.app
#
# The certificate is found as in build-app.sh: the first one of the keychain. List of them:
#   security find-identity -v -p codesigning

set -e

_SHELL="$(ps -p $$ -o comm=)"; # bash || sh || zsh
_SHELL="$(basename "${_SHELL//-/}")"
case ${_SHELL} in
  zsh)
    _DIR="$( cd "$( dirname "${(%):-%x}" )" && pwd -P )"
    ;;
  sh)
    _DIR="$( cd "$( dirname "${0}" )" && pwd -P )"
    ;;
  *)
    _DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd -P )"
    ;;
esac
_ROOT="$(cd "${_DIR}/.." && pwd)"

if [[ -n "${1}" && "${1}" != "--reset" ]]; then
  echo "${0} error: the only argument is '--reset', 1=>${1}<" >&2
  exit 1
fi
RESET_PERMISSION="${1}"

BUILT_APP="${_ROOT}/dist/Clipboard.app"
INSTALLED_APP="${INSTALLED_APP:-/Applications/Clipboard.app}"

if [[ ! -d "${BUILT_APP}" ]]; then
  echo "${0} error: build the app first, BUILT_APP=>${BUILT_APP}<" >&2
  exit 1
fi
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "${BUILT_APP}/Contents/Info.plist")"

# What macOS compares to decide whether an app is the one which got the permission.
requirement() {
  codesign -d -r- "${1}" 2> /dev/null | sed -n 's/^.*designated => //p'
}

if [[ -d "${INSTALLED_APP}" && "$(requirement "${INSTALLED_APP}")" != "$(requirement "${BUILT_APP}")" ]]; then
  if [[ -z "${SIGN_IDENTITY}" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning | awk '/^ +1\)/ {print $2}')"
  fi
  if [[ -z "${SIGN_IDENTITY}" ]]; then
    echo "${0} error: no certificate to sign with (security find-identity -v -p codesigning), SIGN_IDENTITY=>${SIGN_IDENTITY}<" >&2
    exit 1
  fi
  if ! codesign --force --sign "${SIGN_IDENTITY}" "${INSTALLED_APP}"; then
    echo "${0} error: signing failed, the permission was not touched, INSTALLED_APP=>${INSTALLED_APP}<" >&2
    exit 1
  fi
  if [[ "$(requirement "${INSTALLED_APP}")" != "$(requirement "${BUILT_APP}")" ]]; then
    echo "${0} error: signatures still differ, was dist/ built with another certificate? SIGN_IDENTITY=>${SIGN_IDENTITY}<" >&2
    exit 1
  fi
  echo "Signed ${INSTALLED_APP} like ${BUILT_APP}"
  RESET_PERMISSION="--reset"
fi

if [[ "${RESET_PERMISSION}" == "--reset" ]]; then
  tccutil reset Accessibility "${BUNDLE_ID}"
  cat <<EEE

  Allow Accessibility once more, it stays after the next builds:
    Clipboard > Settings > Permissions > Accessibility > Open Settings
  If Clipboard is not in the list: +, then cmd+shift+g and this path:
    ${BUILT_APP}

EEE
else
  echo "Signatures match, the Accessibility permission was not touched"
fi
