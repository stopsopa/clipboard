# Packs dist/Clipboard.app into the two files attached to a release:
#   dist/Clipboard-<version>-arm64.dmg   (with a shortcut to /Applications and README.txt, which
#                                         says to run xattr: the app is not signed by Apple, so
#                                         without it macOS refuses to open it)
#   dist/Clipboard-<version>-arm64.zip
#
# Usage, from any directory, after scripts/build-app.sh:
#   /bin/bash scripts/package-app.sh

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

APP="${_ROOT}/dist/Clipboard.app"
if [[ ! -d "${APP}" ]]; then
  echo "${0} error: run scripts/build-app.sh first, APP=>${APP}<" >&2
  exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "${APP}/Contents/Info.plist")"
NAME="${_ROOT}/dist/Clipboard-${VERSION}-arm64"

STAGE="$(mktemp -d)"
trap 'rm -rf "${STAGE}"' EXIT
ditto "${APP}" "${STAGE}/Clipboard.app"
ln -s /Applications "${STAGE}/Applications"
cat <<EEE > "${STAGE}/README.txt"
Clipboard ${VERSION}

1. Drag Clipboard to Applications.

2. Run this once in Terminal, otherwise macOS refuses to open the app
   (it is not signed with an Apple certificate):

   xattr -cr "/Applications/Clipboard.app"

3. Open Clipboard. Settings shows the Permissions tab with a button for each
   permission which is missing.

After every update repeat steps 2 and 3.

https://github.com/stopsopa/clipboard
EEE

rm -f "${NAME}.dmg" "${NAME}.zip"
hdiutil create -quiet -volname "Clipboard" -srcfolder "${STAGE}" -format UDZO "${NAME}.dmg"
ditto -c -k --keepParent "${APP}" "${NAME}.zip"

cat <<EEE
Packed:
  ${NAME}.dmg
  ${NAME}.zip
EEE
