# Install Pilcrow on Windows

Pilcrow runs as a native Windows app. It uses the Microsoft Edge WebView2 Runtime to display documents and review cards.

1. Extract the Windows ZIP into a folder, such as `Documents\Pilcrow`.
2. Open `Pilcrow.exe` from that folder. Keep the DLLs, JavaScript files, and `Help` folder beside the executable.
3. If Pilcrow reports that it cannot start WebView2, install the [Evergreen WebView2 Runtime](https://developer.microsoft.com/en-us/microsoft-edge/webview2/#download-section). Then open Pilcrow again.
4. If Windows reports a missing Visual C++ runtime DLL, install the matching [Microsoft Visual C++ Redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist).

Pilcrow stores its collection and media in `%APPDATA%\Pilcrow`. To try an existing collection, quit Pilcrow and copy the collection and its media folder into a separate test folder. Set `PILCROW_DATA` to the parent of that test `Pilcrow` folder before starting the app. Do not use the test collection while it is open in Anki or another copy of Pilcrow.

To copy PBIR decks between Pilcrow and the Windows version of Anki, quit Anki first. In Pilcrow, choose **File > Copy PBIR Decks from Anki…** or **Copy PBIR Decks to Anki…**, and pick the Anki profile if asked. The destination's PBIR decks are replaced. Pilcrow backs up both collections before it copies.
