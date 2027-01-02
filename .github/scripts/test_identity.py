import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
HOLDER = "José Manuel Cotarelo Linares (Hesperia Labs)"


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class Identity(unittest.TestCase):
    """Who Vaelik is from, and the names its data is kept under (ADR-011)."""

    def test_the_data_folder_of_windows(self):
        """path_provider makes it %APPDATA%\\CompanyName\\ProductName: with
        another of either, the app starts empty and the data is left behind."""
        values = dict(re.findall(r'^\s*VALUE "(\w+)", "([^"]*)"', read("app/windows/runner/Runner.rc"), re.M))
        self.assertEqual((values["CompanyName"], values["ProductName"]), ("Hesperia Labs", "Vaelik"))

    def test_the_data_folder_elsewhere(self):
        for path, line in [
            ("app/macos/Runner/Configs/AppInfo.xcconfig", "PRODUCT_BUNDLE_IDENTIFIER = com.hesperialabs.vaelik\n"),
            ("app/linux/CMakeLists.txt", 'set(APPLICATION_ID "com.hesperialabs.vaelik")\n'),
            ("app/android/app/build.gradle.kts", 'applicationId = "com.hesperialabs.vaelik"\n'),
        ]:
            with self.subTest(path=path):
                self.assertIn(line, read(path))
        # iOS says it once for each configuration: Debug, Profile and Release.
        ids = re.findall(r"PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);", read("app/ios/Runner.xcodeproj/project.pbxproj"))
        self.assertEqual([i for i in ids if not i.endswith(".RunnerTests")], ["com.hesperialabs.vaelik"] * 3)

    def test_the_menu_entry_of_linux(self):
        """A desktop joins a window to its menu entry, and so to its icon and
        its place in the dock, by these names."""
        app_id = re.search(r'^set\(APPLICATION_ID "([^"]+)"\)$', read("app/linux/CMakeLists.txt"), re.M)[1]
        self.assertEqual([p.name for p in (ROOT / "app/linux").glob("*.desktop")], [f"{app_id}.desktop"])
        entry = dict(re.findall(r"^(\w+)=(.*)$", read(f"app/linux/{app_id}.desktop"), re.M))
        self.assertEqual((entry["Icon"], entry["StartupWMClass"]), (app_id, app_id))
        icons = {p.relative_to(ROOT / "app/linux/icons").as_posix() for p in (ROOT / "app/linux/icons").rglob("*.png")}
        self.assertEqual(icons, {f"hicolor/{s}x{s}/apps/{app_id}.png" for s in (48, 128, 256)})
        for path in ["app/linux/install.sh", "app/tool/linux/add-installer.sh"]:
            with self.subTest(path=path):
                self.assertIn(f"\nid={app_id}\n", read(path))

    def test_the_holder(self):
        for path, times in [
            ("LICENSE", 2),
            ("NOTICE", 1),
            ("app/macos/Runner/Configs/AppInfo.xcconfig", 1),
            ("app/windows/runner/Runner.rc", 1),
        ]:
            with self.subTest(path=path):
                self.assertEqual(re.findall(r"Copyright (?:©|\(C\)) \d+ (.*?\))", read(path)), [HOLDER] * times)


if __name__ == "__main__":
    unittest.main()
