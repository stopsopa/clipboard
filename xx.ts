// github edit  : https://github.com/stopsopa/xx/edit/main/templates/xx.ts

// in order to run any xx command with custom export env var:
// (shopt -s expand_aliases; export ENVFILE=.env.ci; xx "docker up")

// 🚀 -
// ✅ -
// ⚙️  -
// 🗑️  -
// 🛑 -
// to call other xx commands from inside any xx command use:
//    shopt -s expand_aliases && source ~/.bashrc
// after that just do:
//   xx <command_name>
const S = "\\";
const GRAY = "\x1b[38;5;244m",
  BLACK = "\x1b[30m",
  RED = "\x1b[31m",
  GREEN = "\x1b[32m",
  YELLOW = "\x1b[33m",
  BLUE = "\x1b[34m",
  MAGENTA = "\x1b[35m",
  CYAN = "\x1b[36m",
  WHITE = "\x1b[37m",
  BOLD = "\x1b[1m",
  REVERSE = "\x1b[7m",
  RESET = "\x1b[0m";

const enter = `printf '\n${GREEN}Press Enter to continue (any other key exits)...${RESET}\n';old=$(stty -g);stty -icanon -echo
IFS= read -r -n1 k 2>/dev/null||IFS= read -r k;stty "$old"
[ -n "$k" ]&&exit 0;`;

const esc = `printf '\n${GREEN}Press any key to continue (Esc to exit)...${RESET}\n';old=$(stty -g);stty -icanon -echo
IFS= read -r -n1 k 2>/dev/null||IFS= read -r k;stty "$old"
[ "$k" = "$(printf '\\033')" ]&&exit 0;`;

type Command = {
  // required. Shell script, written to xx_generated.sh and executed with /bin/bash
  command: string;
  // default: name of the command. Shown under the menu for the selected row
  description?: string;
  // default: false = run straight away
  // true = ask "Run command?" first (XX_CONFIRM=false skips the question)
  confirm?: boolean;
  // default: false = executed with /bin/bash as a separate process
  // true = sourced in the current shell (cd, export, source venv/bin/activate stay after it ends)
  source?: boolean;
  // default: 0. Lower goes first: negative = top, positive = bottom
  // commands with the same order stay in the order of this file
  order?: number;
};

type Commands = Record<string, Command>;

type Ctx = {
  // arguments given after the name of the command: xx <name> [args]
  args: string[];
  // directory xx was called in. The script of the command is executed there,
  // also when this file lives somewhere else (xx --config <path>, XX_CONFIG)
  cwd: string;
  // absolute path of this file
  configPath: string;
  // absolute path of the directory of this file, to reach files living next to it:
  //   command: `/bin/bash "${ctx.configDir}/xx/tool.sh" "\${@}"`
  configDir: string;
};

// quits the running app and waits for it, otherwise "open" would only bring the old build to front
const stopApp = `
pkill -x ClipboardApp || true
while pgrep -x ClipboardApp > /dev/null; do sleep 0.1; done
`;

export default (setup: Commands, ctx: Ctx): Commands => {
  return {
    help: {
      command: `
set -e
cat <<EEE

  🐙 GitHub: $(git ls-remote --get-url origin | awk '{\$1=\$1};1' | tr -d '\\n' | sed -E 's/git@github\\.com:([^/]+)\\/(.+)\\.git/https:\\/\\/github.com\\/\\1\\/\\2/g')

  Clipboard: multi-clipboard for macOS (Swift)

  xx run    build + start in background, for everyday use
            again: builds, then replaces the running app (never two), history and settings stay
  xx dev    faster debug build, stays in this terminal, ctrl+c quits the app
  xx stop   quit the app
  xx build  only build, not needed before run / dev
  xx permissions  Accessibility is allowed but has no effect: build, start over with it

  xx ghrunner start        start the self-hosted GitHub Actions runner of this mac (user ghrunner),
  xx ghrunner stop         stop it, or say whether it runs (status). Jobs for it wait in the queue
  xx ghrunner status       of GitHub until it is started
  xx ghrunner              a menu to choose one of the three

  usage, keys, script contract : README.md
  how to release               : RELEASE.md
  built app                    : dist/Clipboard.app
  default database             : ~/Library/Application Support/Clipboard/clipboard.sqlite

EEE
`,
      description: `what is this project, links`,
    },
    [`build`]: {
      command: `
set -e
/bin/bash scripts/build-app.sh "\${@}"
`,
      description: `build and sign dist/Clipboard.app, optional argument: release (default) or debug  [scripts/build-app.sh]`,
    },
    [`run`]: {
      command: `
set -e
/bin/bash scripts/build-app.sh
${stopApp}
# resets the permission only when the copy in /Applications had another signature. A problem there must not stop the start
/bin/bash scripts/fix-permissions.sh || true
open dist/Clipboard.app
`,
      description: `release build, then (re)start the app in the background`,
    },
    [`permissions`]: {
      command: `
set -e
/bin/bash scripts/build-app.sh
${stopApp}
# the app is started again also when the script fails
trap 'open dist/Clipboard.app' EXIT
/bin/bash scripts/fix-permissions.sh --reset
`,
      description: `Accessibility has no effect: release build, sign the copy in /Applications like dist/, remove the permission, restart the app. Then allow it once by hand  [scripts/fix-permissions.sh]`,
      confirm: true,
    },
    [`dev`]: {
      command: `
set -e
/bin/bash scripts/build-app.sh debug
${stopApp}
trap 'pkill -x ClipboardApp || true' EXIT
echo "app is running, ctrl+c quits it"
# started with "open", not directly: otherwise macOS would check permissions of the terminal instead of the app
LOG="/dev/null"
if [[ -t 1 ]]; then
  LOG="\$(tty)"
fi
open -W --stdout "\${LOG}" --stderr "\${LOG}" dist/Clipboard.app
`,
      description: `debug build, run it attached to this terminal (its output is shown here), ctrl+c quits the app`,
    },
    [`stop`]: {
      command: `
set -e
${stopApp}
echo "app is not running"
`,
      description: `quit the app, no matter if started with run or dev`,
    },
    [`test`]: {
      command: `
set -e
swift test "\${@}"
`,
      description: `unit tests, arguments go to swift test, e.g. --filter StoreTests`,
    },
    [`package`]: {
      command: `
set -e
/bin/bash scripts/build-app.sh
/bin/bash scripts/package-app.sh
`,
      description: `release build + .dmg and .zip in dist/, the same files as in a GitHub release  [scripts/package-app.sh]`,
    },
    [`ghrunner`]: {
      command: `
set -e

/bin/bash scripts/ghrunner.sh "\${@}"
`,
      description: `self-hosted GitHub Actions runner of this mac, run as user ghrunner through sudo. Argument: start | stop | status, no argument: a menu to choose one  [scripts/ghrunner.sh]`,
    },

    ...setup,
  };
};
