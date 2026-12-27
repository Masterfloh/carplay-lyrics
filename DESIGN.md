# Interface direction

Mode: Operate. Code-first native application, chosen from the user's concrete brief; no branding interview or paid assets.

Use the system font and SF Symbols. Phone screens follow system light/dark appearance with native TabView, NavigationStack, List and Form. Accent is system teal; statuses always include text. Three tabs: Now Playing, Settings, Diagnostics. Prominent session and demo controls, then current content; errors include recovery.

Car surfaces use primary/secondary foreground styles on removable backgrounds. Current text is semibold/bold, 26 pt by default, scalable from 18–34 pt, with a 0.8 minimum scale. Big shows current only; Medium shows current and next; Compact adds title at 12 pt with current at 22 pt. Spacing 8 pt, content padding 12 pt. Current and next each wrap to two rows. Extremely long strings use a word-boundary excerpt with an ellipsis and full VoiceOver text instead of mid-word clipping; the phone shows the complete line. System rendering controls actual tint and background removal.

Live Activity small shares the car card, medium/Lock Screen adds title; Dynamic Island compact/minimal uses a lyric symbol and short status, expanded shows the card. Do not animate continuously. Respect Reduce Motion. A stale activity must say it is stale rather than claim old lyrics are live.

Snapshots must cover all presets, states, light/dark and rendering modes using the same view implementations. ImageRenderer snapshots validate layout, not WidgetKit scheduling, actual wallpaper contrast or car distance. Physical tests remain required.
