import plistlib
import struct
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1]) as archive:
    assert archive.testzip() is None
    prefix = "Payload/Cloudora.app/"
    info = plistlib.loads(archive.read(prefix + "Info.plist"))
    assert info["CFBundleIdentifier"] == "pl.torvin.cloudora"
    assert info["MinimumOSVersion"] == "15.0" and set(info["UIDeviceFamily"]) == {1, 2}
    assert info["CFBundleSupportedPlatforms"] == ["iPhoneOS"]
    assert not any(n.endswith((".p12", ".mobileprovision")) or "/_CodeSignature/" in n for n in archive.namelist())
    data = archive.read(prefix + info["CFBundleExecutable"])
    magic, cpu, _, kind, count = struct.unpack_from("<5I", data)
    assert (magic, cpu, kind) == (0xfeedfacf, 0x100000c, 2)
    pos = 32
    platform = None
    for _ in range(count):
        cmd, size = struct.unpack_from("<2I", data, pos)
        assert cmd != 0x1d
        if cmd == 0x32:
            platform, minimum = struct.unpack_from("<2I", data, pos + 8)
            assert minimum == 0xf0000
        pos += size
    assert platform == 2
    print(info["CFBundleShortVersionString"], info["CFBundleVersion"], "ARM64 iPhoneOS 15.0 unsigned")
