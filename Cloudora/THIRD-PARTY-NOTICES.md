# Third-party software

Cloudora Modern links the unmodified AMSMB2 4.0.3 dynamic library, which includes libsmb2. These libraries are licensed under the GNU LGPL 2.1. The license text accompanies the app in `AMSMB2-LICENSE.txt`.

Source and build instructions are available from the [AMSMB2 4.0.3 repository](https://github.com/amosavian/AMSMB2/tree/4.0.3) and its pinned [libsmb2 source](https://github.com/sahlberg/libsmb2/tree/aff9fa6ba9f41cfd3c15d184554601ec3f6d8d03). Clone AMSMB2 with its submodule to build the full library.

To use a modified, interface-compatible library, build it for the same iOS architecture and deployment target. Replace the embedded AMSMB2 library under `Payload/Cloudora.app/Frameworks` while keeping its name, then sign the embedded library and app with your normal installation tool. Cloudora also builds directly against a locally substituted Swift package in Xcode. You may reverse engineer the combination for debugging modifications to the LGPL components.

Cloudora uses [SwiftSFTP 3.1.0](https://github.com/RuiNelson/SwiftSFTP/tree/v3.1.0) under Apache License 2.0. The dependency links libssh2 under its BSD-style license and OpenSSL under Apache License 2.0. The corresponding source revisions are [libssh2](https://github.com/libssh2/libssh2/tree/d26124625605d33d7e8f23ff699c45cb5b00b69e) and [OpenSSL](https://github.com/openssl/openssl/tree/a21f77dbc99c242b73b5b420714a2cd36bee084a). License texts accompany the app. SwiftSFTP also uses PathWorks and SwiftLog, which carry their own notices.
