# Browser Window Drag

An unofficial macOS menu bar utility that restores window dragging from empty space around the tab strip. The current version supports Google Chrome.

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
2. With Chrome open, choose **Chromeの操作を許可…** (Allow control of Chrome) for lower-latency movement. This uses the macOS Automation permission for Chrome.
3. Left-drag the empty space around the top-left window buttons, above an inactive tab, or after the new-tab button to move the Chrome window.

Run the utility while standard window dragging is affected. Choose **終了** (Quit) from the menu to stop it.

## License

[MIT](LICENSE)
