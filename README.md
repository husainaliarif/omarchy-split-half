# Split Half for Omarchy

See your monitor's size, and share the screen between two, three or four windows, from the Omarchy bar.

![Split Half popup](preview.png)

## Install

```sh
omarchy plugin add https://github.com/husainaliarif/omarchy-split-half.git --enable
```

## Monitor

Click the split icon in the bar. The popup shows the focused monitor: its name, size in inches, resolution, refresh rate and scale. With more than one monitor it follows the one you are on. A monitor that does not report its physical size shows its resolution instead.

## Split

Pick a layout, check the sketch to see which window goes where, and press **Split**.

| Layout | Windows | Places |
|---|---|---|
| Half | 2 | Two equal halves |
| 70 / 30 | 2 | A large one and a small one |
| Thirds | 3 | Three equal columns |
| Quarters | 4 | Two over two |

**Swap** trades the windows' places; with three or four, each moves on to the next place. **Undo** puts every window back where it was, even after several layouts in a row.

- With more windows open than the layout holds, tick the ones you want. The last used are ticked at first, and the others stay where they are, behind.
- Windows keep their order: the one further left stays on the left.
- On a monitor that stands upright, halves, 70 / 30 and thirds are stacked from top to bottom.
- Two tiled windows with the dwindle layout to themselves stay tiled in Half and 70 / 30. In every other case the windows float.
- Fullscreen windows leave fullscreen first. Undo brings the ones you split back to it.
- Floating windows leave room for titlebars, and for the Omarchy dock when it is set to always show.
- Pinned windows, and windows on other workspaces, are left alone.

## More than one monitor

Split, Swap, Undo and the shortcut work on the monitor you are on, and leave the others alone. Each monitor's split has its own Undo.

With two or more connected, every window in the popup has a **Move to** button. It sends the window to the next monitor, from left to right and then back to the first, and you stay where you are. A floating window that is too large for that monitor is made smaller.

If you unplug a monitor after a split, or move the split to another one, Undo follows the windows and puts them back in the same places on the monitor they are on now. On a monitor of another size those places are scaled to fit.

It shares the space between windows. It does not turn one monitor into two virtual ones.

## Keyboard shortcut

The plugin adds no key by itself. For `Super + H`, add this line to `~/.config/hypr/bindings.lua`:

```lua
o.bind("SUPER + H", "Split screen", "omarchy-shell io.github.husainaliarif.split-half toggle")
```

It splits the windows you used last in the layout picked in the popup, and pressed again it undoes that. With too few windows for the layout, it splits two in half.

## Limits

- Two tiled windows can be one pixel off when the space does not divide evenly.
- Some apps refuse to go below a size of their own. The popup says so when the sizes are not exact.
- With three or more tiled windows, Undo tiles them again, but the tiles can come back in other places, sizes or directions.
- Undo is kept for each workspace until you log out, in `$XDG_RUNTIME_DIR/omarchy-split-half/`.

## Safety

It only moves, resizes, floats and focuses windows through Hyprland, and never closes one. It uses no network, and reads your windows only while the popup is open or when you use the shortcut.

`bash tests/test.sh` checks the script against a stand-in for Hyprland, never your real windows.

## Dependencies

Omarchy with Hyprland 0.57 or later and its Lua config. Bash, coreutils and jq, which Omarchy already has.

## Remove

```sh
omarchy plugin remove io.github.husainaliarif.split-half
```

If you added the keyboard shortcut, delete its line from `~/.config/hypr/bindings.lua`.

## License

MIT
