import json
import plistlib
import tempfile
import unittest
import zipfile
from pathlib import Path
from source import generate


class TestSource(unittest.TestCase):
    def test_metadata(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp)
            source = path / "apps.json"
            source.write_text('{"apps":[]}')
            archive = path / "fixture.zip"
            for version in ["0.1.0", "0.2.0", "0.2.0"]:
                info = dict(CFBundleIdentifier="pl.torvin.cloudora", CFBundleShortVersionString=version,
                            CFBundleVersion="2", MinimumOSVersion="15.0", NSLocalNetworkUsageDescription="Test")
                with zipfile.ZipFile(archive, "w") as z:
                    z.writestr("Payload/Cloudora.app/Info.plist", plistlib.dumps(info))
                    z.writestr("Payload/Cloudora.app/Cloudora", b"test fixture")
                generate(path, archive, "https://example.org/repository/")
            app = json.loads(source.read_text())["apps"][0]
            self.assertEqual([x["version"] for x in app["versions"]], ["0.2.0", "0.1.0"])
            self.assertEqual(app["size"], archive.stat().st_size)
            self.assertEqual(app["downloadURL"], "https://example.org/repository/apps/Cloudora-Modern-0.2.0.ipa")
            self.assertEqual(app["appPermissions"]["privacy"]["NSLocalNetworkUsageDescription"], "Test")
            with self.assertRaises(ValueError):
                generate(path, archive, "http://example.org")


if __name__ == "__main__":
    unittest.main()
