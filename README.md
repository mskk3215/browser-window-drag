# Browser Window Drag

If dragging the empty space at the top of a Chrome window no longer moves it, Browser Window Drag restores that gesture. It's an unofficial macOS menu bar app for Google Chrome.

## Features

- **Grab the window in familiar places.** Drag the space after the tabs, the gap around the window buttons, or the thin strip above an inactive tab.
- **Keep tabs and window buttons usable.** Regular clicks on tabs and the close, minimize, and zoom buttons still work.
- **Reduce the lag between the window and pointer.** Optional macOS Automation permission lets the app update Chrome's window position directly for more responsive dragging.

Tested with Google Chrome on macOS 27.2.1 on Apple silicon.

## Build and run

Install the [Command Line Tools for Xcode](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools), then run these commands from the project folder.

```sh
bash build.sh
open "build/Browser Window Drag.app"
```

The build produces an ad hoc signed app for local use.

## First launch

1. Open the window icon in the menu bar, choose **アクセシビリティを許可…** (Allow Accessibility), and grant access in System Settings.
2. (Optional) With Chrome open, choose **Chromeの操作を許可…** (Allow control of Chrome) for more responsive dragging.
3. Left-drag the empty space around the top-left window buttons, above an inactive tab, or after the new-tab button to move the Chrome window.

Run the utility while standard window dragging is affected. Choose **終了** (Quit) from the menu to stop it.

## License

[MIT](LICENSE)
