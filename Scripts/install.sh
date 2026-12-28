#!/bin/zsh
set -eu
die() { print -u2 -- "$*"; exit 1; }

(( $# <= 1 )) || die "用法  Scripts/install.sh [应用程序目录]"
directory="/Applications"
if (( $# == 1 )); then
    [[ -n "$1" ]] || die "请指定应用程序目录。"
    directory="$1"
elif [[ ! -e "$directory/Longterm.app" && ( -e "$HOME/Applications/Longterm.app" || ! -w "$directory" ) ]]; then
    directory="$HOME/Applications"
fi
mkdir -p -- "$directory"
directory="$(cd "$directory" && pwd -P)"
target="$directory/Longterm.app"
cd "$(dirname "$0")/.."

check_destination() {
    [[ ! -L "$target" ]] || die "目标是符号链接，未替换。请指定实际的应用程序目录。"
    if [[ -e "$target" ]]; then
        [[ "$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist" 2>/dev/null)" == app.longterm.mac ]] ||
            die "同名文件不是 Longterm，未替换。"
        if lsof -t -a -c Longterm "$target/Contents/MacOS/Longterm" >/dev/null 2>&1; then
            die "请先在 Longterm 中按 ⌘Q 退出，再运行安装命令。计划和设置会保留。"
        fi
    fi
    [[ -w "$directory" ]] || die "无法写入 $directory。可指定可写目录，例如 ~/Applications。"
}
check_destination
[[ "$directory" != "$PWD/dist" ]] || die "dist 是打包目录，请指定其他安装目录。"
autoload -Uz is-at-least
is-at-least 26 "$(sw_vers -productVersion)" || die "Longterm 需要 macOS 26 或更高版本。"
xcode_version="$(xcodebuild -version 2>/dev/null | awk '/^Xcode / {print $2; exit}')"
is-at-least 26 "$xcode_version" || die "请先安装并打开 Xcode 26 或更高版本，完成首次设置。"
command -v npm >/dev/null && command -v node >/dev/null || die "请先安装带 npm 的 Node.js 22.19 或更高版本。"
node -e 'const [major,minor] = process.versions.node.split(".").map(Number); process.exit(major > 22 || (major === 22 && minor >= 19) ? 0 : 1)' ||
    die "请先更新到 Node.js 22.19 或更高版本。"

print "正在准备依赖并编译 Longterm…"
Scripts/package.sh
check_destination
stage="$(mktemp -d "$directory/.longterm-install.XXXXXXXX")"
staged="$stage/Longterm.app"
ditto dist/Longterm.app "$staged"
codesign --verify --deep --strict "$staged"
if [[ -e "$target" ]]; then
    backup="$(mktemp -d -t Longterm-backup)/Longterm.app"
    ditto "$target" "$backup"
    diff -qr "$target" "$backup" >/dev/null || die "无法核对备份，原应用保持不变。"
    print "旧版应用已备份到 $backup"
    mv "$target" "$stage/previous.app"
fi
if ! mv "$staged" "$target"; then
    if [[ -e "$stage/previous.app" && ! -e "$target" ]]; then
        mv "$stage/previous.app" "$target"
    fi
    die "安装失败，请检查目录权限。"
fi
if ! codesign --verify --deep --strict "$target"; then
    mv "$target" "$staged"
    if [[ -e "$stage/previous.app" ]]; then
        mv "$stage/previous.app" "$target"
    fi
    die "未通过签名检查，已撤销这次安装。"
fi
if [[ -d "$stage/previous.app" ]]; then
    rm -rf -- "$stage/previous.app"
fi
rmdir "$stage"
print "安装完成。请打开 $target，点击「看示例，了解用法」或直接写下目标。"
