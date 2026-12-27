# Interface

Native and plain: the system font, SF Symbols, `TabView`, `NavigationStack`, `Form`. The phone app follows the system's light and dark appearance; the accent is teal. A state is always written out, never shown by color alone.

## The lyrics card

One view, `LyricCard`, draws the widget, the Live Activity, the Lock Screen and the preview in Settings.

```
Runaway (U & I)          13 pt, faded
Current line             bold, up to 26 pt (18–34 in Settings), white
Next line                faded, about 60 % of the current line
```

| Layout | Shows |
| --- | --- |
| Big | Current line |
| Medium (default) | Title, current line, next line |
| Compact | The same with a smaller current line |

**The current line always wins.** It has to be complete at 18 pt or more (16 pt beside "Paused" or "Offline"). If it is not, the card gives up the title, then the next line, then both, and takes the arrangement that shows the most. "Paused" and "Offline" stand in the title row and are worth more than the next line.

**Text size.** Two rows while the text is large; more rows before it gets smaller than 80 %; never below 14 pt. A line that still does not fit ends with "…" after a whole word. Only a word wider than the card may break. The next line is always at least 2 pt smaller than the current one.

**Color.** Without a background, white text with a soft shadow, because the wallpaper's brightness is unknown. With a background, or when the system tints the widget, the system's primary and secondary colors.

**No animation.** The card changes only when the line does. Scrolling in the app respects Reduce Motion.

A Live Activity that is no longer updated says so instead of showing an old line as current.
