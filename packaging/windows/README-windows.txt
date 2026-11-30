ARTEX Nova for Windows
AGPL-3.0. A derivative of BaaRai/ARTEX (https://github.com/BaaRai/ARTEX).

This package installs the headless engine: nova.exe.
The macOS app is the native SwiftUI console. On Windows, nova.exe serves the same
engine on 127.0.0.1 and a small operator page at http://127.0.0.1:8788/.

After install:
  "C:\Program Files\ARTEX Nova\nova.exe" status
  "C:\Program Files\ARTEX Nova\serve.cmd"

The API token is written to %APPDATA%\ARTEXNova\api-token.
Every API call needs Authorization: Bearer <token>. The page at / is only a shell.

Use this only against systems you own or have written permission to test.
The SwiftUI interface, TLS interception, and the local CA are macOS-only.
HTTP recording, HAR import/export, evidence, retest, and reports work through the CLI and API.
