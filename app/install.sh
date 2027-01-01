#!/bin/sh
# Installs @NAME@ for you, with no password: the app goes in ~/.local/opt/@NAME@, and your
# desktop's list of apps gets an entry for it. Run it again with a newer version to update.
#
#     ./install.sh            install or update
#     ./install.sh --remove   take the app away again. Your pages and settings stay.
set -eu

here="$(cd "$(dirname "$0")" && pwd -P)"
data="${XDG_DATA_HOME:-$HOME/.local/share}"
app="$HOME/.local/opt/@NAME@"
entry="$data/applications/@PROGRAM@.desktop"
icon="$data/icons/hicolor/512x512/apps/@PROGRAM@.png"

tell_desktop() {
  command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database -q "$data/applications" || true
  command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -q -t "$data/icons/hicolor" 2>/dev/null || true
}

if [ "${1:-}" = "--remove" ]; then
  rm -rf "$app"
  rm -f "$entry" "$icon"
  tell_desktop
  echo "@NAME@ is gone. Your pages and settings are still in $data/@NAME@."
  exit 0
fi

# The script engine in the app was made for this version of the C library, and for later ones
libc="$(getconf GNU_LIBC_VERSION 2>/dev/null | cut -d' ' -f2)"
if [ -z "$libc" ] || [ "$(printf '%s\n2.35\n' "$libc" | sort -V | head -n 1)" != "2.35" ]; then
  echo "@NAME@ needs glibc 2.35 or later, as in Ubuntu 22.04, Debian 12 and Fedora 36. This computer has ${libc:-another C library}." >&2
  exit 1
fi

if [ "$here" != "$app" ]; then
  mkdir -p "$(dirname "$app")"
  # The new copy is whole before it takes the place of the old one
  rm -rf "$app.new"
  cp -R "$here" "$app.new"
  rm -rf "$app.old"
  if [ -e "$app" ]; then mv "$app" "$app.old"; fi
  mv "$app.new" "$app"
  rm -rf "$app.old"
fi

mkdir -p "$(dirname "$entry")" "$(dirname "$icon")"
cp "$app/Resources/@PROGRAM@.png" "$icon"
cat > "$entry" <<END
[Desktop Entry]
Type=Application
Name=@NAME@
GenericName=Markdown editor
Comment=Write pages with sums, tables, diagrams and code that runs
Exec="$app/bin/@PROGRAM@" %F
Icon=@PROGRAM@
Terminal=false
Categories=Office;TextEditor;
MimeType=text/markdown;application/pdf;
StartupWMClass=@NAME@
END
tell_desktop
echo "@NAME@ is installed. Open it from your desktop's list of apps, or run $app/bin/@PROGRAM@"

# @NAME@ uses these when the computer has them
if [ -z "$(ls /usr/share/hunspell/*.dic /usr/share/myspell/*.dic /usr/share/myspell/dicts/*.dic 2>/dev/null)" ]; then
  echo "To have it check your spelling, install hunspell and the dictionary of your language, like hunspell-en-us."
fi
if ! command -v tesseract >/dev/null 2>&1; then
  echo "To have it find the words in pictures, install tesseract, which Debian and Ubuntu call tesseract-ocr."
fi
