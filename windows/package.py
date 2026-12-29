"""Build, extract and smoke-test the Windows x64 distribution."""
import hashlib
from pathlib import Path
import platform
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
VERSION = plistlib.loads((ROOT / "Info.plist").read_bytes())["CFBundleShortVersionString"]
NAME = f"Agent-Tree-{VERSION}-Windows-x64-Beta"


def build():
    if sys.platform != "win32" or platform.machine().upper() != "AMD64" or sys.maxsize <= 2**32:
        raise SystemExit("Use 64-bit Python on Windows x64")
    dest = ROOT / "dist"
    dest.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        png = (ROOT / "Artwork/preview.png").read_bytes()
        assert struct.unpack(">II", png[16:24]) == (256, 256)
        icon = work / "AgentTree.ico"
        icon.write_bytes(struct.pack("<HHHBBBBHHII", 0, 1, 1, 0, 0, 0, 0, 1, 32, len(png), 22) + png)
        numbers = tuple(map(int, VERSION.split("."))) + (0,)
        version_file = work / "version.txt"
        fields = {"CompanyName": "Wilson (wilsoniu)", "FileDescription": "Agent Tree for Windows (Beta)",
                  "ProductName": "Agent Tree", "ProductVersion": VERSION, "FileVersion": VERSION,
                  "LegalCopyright": "Copyright 2026 Wilson (wilsoniu)", "OriginalFilename": "AgentTree.exe"}
        entries = ",".join(f"StringStruct({k!r},{v!r})" for k,v in fields.items())
        version_file.write_text(f"""VSVersionInfo(ffi=FixedFileInfo(filevers={numbers},prodvers={numbers},
mask=63,flags=2,OS=262148,fileType=1,subtype=0,date=(0,0)),kids=[
StringFileInfo([StringTable('040904B0',[{entries}])]),VarFileInfo([VarStruct('Translation',[1033,1200])])])""")
        subprocess.run([sys.executable, "-m", "PyInstaller", "--noconfirm", "--clean", "--windowed",
                        "--onedir", "--noupx", "--name", "AgentTree", "--icon", str(icon),
                        "--version-file", str(version_file), str(ROOT / "windows/agent_tree.py")],
                       cwd=work, check=True)
        bundle = work / "dist/AgentTree"
        shutil.copy(ROOT / "LICENSE", bundle / "LICENSE.txt")
        shutil.copy(ROOT / "windows/README.md", bundle / "START-HERE.txt")
        shutil.copy(Path(sys.base_prefix) / "LICENSE.txt", bundle / "PYTHON-LICENSE.txt")
        for name in ("tk8.6", "tcl8.6"):
            notice = Path(sys.base_prefix) / "tcl" / name / "license.terms"
            if notice.exists():
                shutil.copy(notice, bundle / (name + "-license.txt"))
        path = dest / (NAME + ".zip")
        with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as archive:
            for p in sorted(bundle.rglob("*")):
                if p.is_file():
                    archive.write(p, Path(NAME) / p.relative_to(bundle))
        with zipfile.ZipFile(path) as archive:
            archive.extractall(work / "test extraction")
        exe = work / "test extraction" / NAME / "AgentTree.exe"
        data = exe.read_bytes()
        offset = struct.unpack_from("<I", data, 0x3C)[0]
        assert data[offset:offset+6] == b"PE\0\0\x64\x86"
        subprocess.run([str(exe), "--smoke-test"], cwd=exe.parent, timeout=90, check=True)
        print("Verified extracted Windows beta", hashlib.sha256(path.read_bytes()).hexdigest(), path.name)


if __name__ == "__main__":
    build()
