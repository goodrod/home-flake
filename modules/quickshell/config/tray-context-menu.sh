#!/bin/sh
# Ask a tray item without a DBus menu to show its own context menu at the
# cursor. Quickshell only exposes SecondaryActivate for those, which per the
# StatusNotifierItem spec means middle-click, so Wine apps (Battle.net)
# ignored right-clicks. Usage: tray-context-menu.sh <item Id>
id="$1"
pos=$(hyprctl cursorpos | tr -d ' ')
x=${pos%,*}
y=${pos#*,}
items=$(busctl --user get-property org.kde.StatusNotifierWatcher /StatusNotifierWatcher \
  org.kde.StatusNotifierWatcher RegisteredStatusNotifierItems | grep -o '"[^"]*"' | tr -d '"')
for entry in $items; do
  case "$entry" in
    */*) svc=${entry%%/*}; path=/${entry#*/} ;;
    *) svc=$entry; path=/StatusNotifierItem ;;
  esac
  if busctl --user get-property "$svc" "$path" org.kde.StatusNotifierItem Id 2>/dev/null \
    | grep -qxF "s \"$id\""; then
    exec busctl --user call "$svc" "$path" org.kde.StatusNotifierItem ContextMenu ii "$x" "$y"
  fi
done
echo "no tray item with Id $id" >&2
exit 1
