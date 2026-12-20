# Third-party software

Cloudora Modern links the unmodified AMSMB2 4.0.3 dynamic library, which includes libsmb2. These libraries are licensed under the GNU LGPL 2.1. The license text accompanies the app in `AMSMB2-LICENSE.txt`.

Source and build instructions are available from the [AMSMB2 4.0.3 repository](https://github.com/amosavian/AMSMB2/tree/4.0.3) and its pinned [libsmb2 source](https://github.com/sahlberg/libsmb2/tree/aff9fa6ba9f41cfd3c15d184554601ec3f6d8d03). Clone AMSMB2 with its submodule to build the full library.

To use a modified, interface-compatible library, build it for the same iOS architecture and deployment target. Replace the embedded AMSMB2 library under `Payload/Cloudora.app/Frameworks` while keeping its name, then sign the embedded library and app with your normal installation tool. Cloudora also builds directly against a locally substituted Swift package in Xcode. You may reverse engineer the combination for debugging modifications to the LGPL components.

Cloudora uses [Citadel 0.10.0](https://github.com/orlandos-nl/Citadel/tree/0.10.0) for SSH and SFTP. Its Swift package also uses SwiftNIO, the Joannis SwiftNIO SSH fork, Swift Crypto, BigInt, ColorizeSwift and SwiftLog. The component licenses accompany the app.
