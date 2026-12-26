import hashlib
import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"scripts"))
import sdk_artifacts as sdk

COMMIT="a"*40


def ar(body):
    header=(b"a.o/".ljust(16)+b"0".ljust(12)+b"0".ljust(6)+b"0".ljust(6)+b"100644".ljust(8)+str(len(body)).encode().ljust(10)+b"`\n")
    return b"!<arch>\n"+header+body+(b"\n" if len(body)%2 else b"")


def fake_obj(kind):
    # Header-only synthetic fixtures are intentionally NOT linkable libraries.
    if kind=="elf64": return b"\x7fELF\x02\x01"+bytes(10)+b"\x01\x00\x3e\x00"+bytes(44)
    if kind in ("macho-x64","macho-arm64"):
        return struct.pack("<IIIIIIII",0xFEEDFACF,0x01000007 if kind.endswith("x64") else 0x0100000C,0,1,0,0,0,0)
    return (b"\x64\x86" if kind=="coff64" else b"\x4c\x01")+bytes(18)


def fixture_archive(kind):
    if kind=="universal":
        a,b=(ar(fake_obj(k)) for k in ("macho-x64","macho-arm64"))
        return struct.pack(">II",0xCAFEBABE,2)+struct.pack(">IIIII",0x01000007,0,48,len(a),0)+struct.pack(">IIIII",0x0100000C,0,48+len(a),len(b),0)+a+b
    return ar(fake_obj(kind))


def create_zip(path, invalid=None):
    with zipfile.ZipFile(path,"w") as z:
        h="\n".join(f"#define EGE_VERSION_{f} {v}" for f,v in zip(("MAJOR","MINOR","PATCH"),(26,12,0)))
        for f in ("ege.h","ege.zh_CN.h"):
            z.writestr("ege-26.12.0/include/"+f,h)
        z.writestr("ege-26.12.0/demo/sample.cpp","int main(){}")
        z.writestr("ege-26.12.0/version.txt","26.12.0\n")
        z.writestr("ege-26.12.0/source-commit.txt",COMMIT+"\n")
        z.writestr("ege-26.12.0/source-submodules.txt"," "+"b"*40+" 3rdparty/ccap\n")
        for p,kind in sdk.REQUIRED.items():
            z.writestr("ege-26.12.0/"+p,fixture_archive("coff64" if p==invalid else kind))
        z.writestr("ege-26.12.0/lib/vs2010/old.lib",b"legacy")


class SDKTest(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory(); self.addCleanup(self.temp.cleanup)
        self.base=Path(self.temp.name); self.root=self.base/"sdk"; self.root.mkdir()
        subprocess.run(["git","init","-q",str(self.root)],check=True)
        (self.root/"version.txt").write_text("25.11.0\n")
        subprocess.run(["git","-C",str(self.root),"add","version.txt"],check=True)
        subprocess.run(["git","-C",str(self.root),"-c","user.name=SDK Test","-c","user.email=sdk-test@example.invalid","commit","-qm","initial"],check=True)
        self.archive=self.base/"core.zip"; create_zip(self.archive)
    def test_import_and_tamper(self):
        sdk.import_zip(self.archive,sdk.digest(self.archive),COMMIT,self.root)
        m=sdk.verify_tree(self.root)
        self.assertEqual(m["source_commit"],COMMIT)
        self.assertFalse((self.root/"lib/vs2010").exists())
        dest=self.base/"windows"; sdk.stage_windows(self.root,dest)
        self.assertEqual({p.name for p in (dest/"lib").iterdir()},{"msvc","mingw64","redpanda","codeblocks"})
        (self.root/"demo/sample.cpp").write_text("modified")
        with self.assertRaisesRegex(ValueError,"manifest"):
            sdk.verify_tree(self.root)
    def test_wrong_sha_no_write(self):
        with self.assertRaisesRegex(ValueError,"SHA-256 mismatch"):
            sdk.import_zip(self.archive,"b"*64,COMMIT,self.root)
        self.assertEqual((self.root/"version.txt").read_text(),"25.11.0\n")
    def test_wrong_source_no_write(self):
        with self.assertRaisesRegex(ValueError,"source commit"):
            sdk.import_zip(self.archive,sdk.digest(self.archive),"b"*40,self.root)
        self.assertFalse((self.root/sdk.MANIFEST).exists())
    def test_wrong_native_format_no_write(self):
        archive=self.base/"bad.zip"; create_zip(archive,"lib/linux/x86_64/libgraphics.a")
        with self.assertRaisesRegex(ValueError,"non-elf64"):
            sdk.import_zip(archive,sdk.digest(archive),COMMIT,self.root)
        self.assertFalse((self.root/sdk.MANIFEST).exists())
    def test_dirty_payload_no_write(self):
        (self.root/"version.txt").write_text("local change")
        with self.assertRaisesRegex(ValueError,"local edits"):
            sdk.import_zip(self.archive,sdk.digest(self.archive),COMMIT,self.root)
        self.assertEqual((self.root/"version.txt").read_text(),"local change")
    def test_traversal_no_write(self):
        bad=self.base/"traversal.zip"
        with zipfile.ZipFile(bad,"w") as z: z.writestr("../escaped",b"x")
        with self.assertRaisesRegex(ValueError,"unsafe archive path"):
            sdk.import_zip(bad,sdk.digest(bad),COMMIT,self.root)
        self.assertFalse((self.base/"escaped").exists())
    def test_submodule_mismatch_rejected(self):
        sdk.import_zip(self.archive,sdk.digest(self.archive),COMMIT,self.root)
        (self.root/"source-submodules.txt").write_text("+"+"b"*40+" 3rdparty/ccap\n")
        with self.assertRaisesRegex(ValueError,"invalid source-submodules"):
            sdk.verify_tree(self.root)
    def test_fallback_component_manifest(self):
        with zipfile.ZipFile(self.archive,"a") as z:
            components={"version":sdk.VERSION,"source_commit":COMMIT,"candidate_only":True,
                        "components":[{"path":path,"source_commit":COMMIT,
                                       "file_sha256":hashlib.sha256(fixture_archive(kind)).hexdigest()}
                                      for path,kind in sdk.REQUIRED.items()]}
            z.writestr("ege-26.12.0/"+sdk.COMPONENTS,json.dumps(components))
        sdk.import_zip(self.archive,sdk.digest(self.archive),COMMIT,self.root)
        self.assertIn(sdk.COMPONENTS,sdk.verify_tree(self.root)["files"])
        manifest=self.root/sdk.COMPONENTS
        components=json.loads(manifest.read_text())
        components["components"][0]["file_sha256"]="b"*64
        manifest.write_text(json.dumps(components))
        with self.assertRaisesRegex(ValueError,"fallback component SHA mismatch"):
            sdk.verify_tree(self.root)
    def test_archive_build_info_consistency(self):
        sdk.import_zip(self.archive,sdk.digest(self.archive),COMMIT,self.root)
        info={"candidate_only":True,"version":sdk.VERSION,"source_commit":COMMIT,
              "source_archive_sha256":sdk.digest(self.archive),"sdk_commit":"d"*40,
              "installer_commit":"e"*40}
        target=self.root/"sdk-build-info.json"
        target.write_text(json.dumps(info))
        sdk.verify_tree(self.root)
        info["source_commit"]="c"*40
        target.write_text(json.dumps(info))
        with self.assertRaisesRegex(ValueError,"archive build provenance"):
            sdk.verify_tree(self.root)
    def test_wrong_mac_archive(self):
        with self.assertRaisesRegex(ValueError,"not universal"):
            sdk.verify_archive(ar(fake_obj("coff64")),"universal")


if __name__=="__main__": unittest.main()
