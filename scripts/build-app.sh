# Builds dist/Clipboard.app: compiles the SwiftPM package, assembles the bundle and signs it.
#
# Usage, from any directory:
#   /bin/bash scripts/build-app.sh          # release build
#   /bin/bash scripts/build-app.sh debug    # debug build
#   SIGN_IDENTITY="<name or hash>" /bin/bash scripts/build-app.sh
#
# Signing matters: macOS ties the Accessibility and clipboard permissions to the
# signature, so an ad-hoc signed build loses them after every rebuild. By default the
# first code signing identity in the keychain is used.
#
# The version comes from version.txt, which only release-please changes (see RELEASE.md).
# The window shows it only in builds of the release pipeline, which sets RELEASE=true:
#   RELEASE=true /bin/bash scripts/build-app.sh   # window shows e.g. "v0.1.0"
# Any other build shows the first 5 characters of the commit it was built from, e.g. "391b6",
# because it may contain changes which are not released yet. Outside of git it shows "dev".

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

CONFIG="${1:-release}"
if [[ "${CONFIG}" != "release" && "${CONFIG}" != "debug" ]]; then
  echo "${0} error: first argument must be 'release' or 'debug', CONFIG=>${CONFIG}<" >&2
  exit 1
fi

VERSION="$(cat "${_ROOT}/version.txt")"
if [[ ! "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+ ]]; then
  echo "${0} error: version.txt doesn't contain a version, VERSION=>${VERSION}<" >&2
  exit 1
fi

if [[ -z "${SIGN_IDENTITY}" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning | awk '/^ +1\)/ {print $2}')"
fi
if [[ -z "${SIGN_IDENTITY}" ]]; then
  echo "${0} warning: no signing identity found, signing ad-hoc: permissions will be lost on every rebuild" >&2
  SIGN_IDENTITY="-"
fi

swift build --package-path "${_ROOT}" -c "${CONFIG}" --product ClipboardApp
BIN="$(swift build --package-path "${_ROOT}" -c "${CONFIG}" --show-bin-path)"

APP="${_ROOT}/dist/Clipboard.app"
rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"
cp "${BIN}/ClipboardApp" "${APP}/Contents/MacOS/ClipboardApp"
cp "${_ROOT}/Resources/Info.plist" "${APP}/Contents/Info.plist"
cp "${_ROOT}/Resources/AppIcon.icns" "${APP}/Contents/Resources/AppIcon.icns"
cp "${_ROOT}/Resources/icons/andrsrxn-copy-image.svg" "${APP}/Contents/Resources/MenuBarIcon.svg"
cp "${_ROOT}/Resources/icons/bxl-github.svg" "${APP}/Contents/Resources/GithubIcon.svg"
for KEY in CFBundleShortVersionString CFBundleVersion; do
  /usr/libexec/PlistBuddy -c "Set :${KEY} ${VERSION}" "${APP}/Contents/Info.plist"
done
if [[ "${RELEASE}" == "true" ]]; then
  LABEL="v${VERSION}"
else
  LABEL="$(git -C "${_ROOT}" rev-parse HEAD 2> /dev/null | cut -c1-5)"
fi
/usr/libexec/PlistBuddy -c "Set :ClipboardVersionLabel ${LABEL:-dev}" "${APP}/Contents/Info.plist"
codesign --force --sign "${SIGN_IDENTITY}" "${APP}"

echo "Built ${APP} ${VERSION} (${LABEL:-dev})"
