"""Desktop-only integration test. Recreate a small DLT log and an app directory."""
from pathlib import Path
import struct
import subprocess
import tempfile
import time
import os
import shutil
import unittest

HERE=Path(__file__).resolve().parent
def packet(body, context=b"GEKI546\0", flags=0x3d):
    optional = bytes(4 * (flags & 28).bit_count())
    ext = b"\x41\x01" + context if flags & 1 else b""
    data = optional + ext + body
    return b"DLT\x01" + bytes(12) + struct.pack(">BBH", flags, 1, 4+len(data)) + data


def event(label, offset=0, **kw):
    stamp = time.time_ns()//1000 + offset*1000
    data = packet(b"displayMode "+label+b"\0", **kw)
    return data[:4]+struct.pack("<II", *divmod(stamp, 1000000))+data[12:]


features=Path("opt/nac-unchained/features")
base=features/"06-aa-cluster-map"
work=features/"508-personal-map"
sink=Path("tmp/nacu06-view.dlt")
state=Path("tmp/map508.status")
flt=Path("tmp/nacu06-view.flt")
logs=Path("tmp/dltoffline")


def wait(check,timeout=2.6):
    start=time.monotonic()
    while time.monotonic()<start+timeout:
        if check():return
        time.sleep(.025)
    raise TimeoutError(state.read_text() if state.exists() else "No state")


class Suite(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.top=Path.cwd()
        cls.tmp=tempfile.TemporaryDirectory()
        cls.exe=Path(cls.tmp.name)/"build"
        subprocess.run(["cc","-std=c11","-DLOCAL_508","-Wall","-Wextra","-Werror","-pedantic",
                        "-O2",str(HERE/"map508.c"),"-o",cls.exe],check=True)

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def setUp(self):
        self.home=tempfile.TemporaryDirectory()
        os.chdir(self.home.name)
        for folder in (Path("proc"),logs,base,work):folder.mkdir(parents=True,exist_ok=True)
        self.log=logs/"dlt_offlinetrace_20261215_190000.dlt"
        self.log.write_bytes(event(b"WINDOW",-10000)+packet(b"dummy"*11212)*4)
        (base/"nacu06-clustermap").touch()
        (base/"config").touch()
        shutil.copy(self.exe,work/"map508")
        sink.touch(mode=0o644)
        flt.write_text("GEKI 546\n")
        self.viewer()
        self.proc=subprocess.Popen([work/"map508"])
        wait(lambda:state.is_file() and "READY" in state.read_text())
        self.assertTrue(self.proc.poll() is None)
        self.assertFalse(sink.read_bytes())

    def viewer(self,pid=90,fd=8,child="Z"):
        shutil.rmtree("proc")
        folder=Path("proc")/str(pid)
        (folder/"fd").mkdir(parents=True)
        (folder/"exe").symlink_to((base/"nacu06-clustermap").resolve())
        (folder/"fd"/str(fd)).symlink_to(sink.resolve())
        receiver=Path("proc")/str(pid+200)
        receiver.mkdir()
        (receiver/"stat").write_text(f"{pid+200} (dlt-receive) {child} {pid} 0 0\n")

    def tearDown(self):
        try:
            (work/"DISABLED").touch()
            self.assertEqual(self.proc.wait(timeout=3),0)
        finally:
            if self.proc.poll() is None:
                self.proc.terminate()
                self.proc.wait()
            os.chdir(self.top)
            self.home.cleanup()

    def append(self,buf):
        with self.log.open("ab") as dst:dst.write(buf)

    def send(self,mode):
        prev=sink.read_bytes()
        record=event(mode)
        self.append(record*2)
        wait(lambda:sink.read_bytes()==prev+record)
        return record

    def test_switch_rotate_restart(self):
        self.send(b"WINDOW")
        self.send(b"FULLSCREEN")
        self.log=logs/"dlt_offlinetrace_20261215_190010.dlt"
        self.log.touch()
        sink.unlink()
        sink.touch()
        self.viewer(pid=202,fd=13)
        self.send(b"WINDOW")
        self.send(b"FULLSCREEN")
        wait(lambda: "sent=4 last=FULLSCREEN" in state.read_text())
        self.assertIn("rotated=1",state.read_text())

    def test_native_recovery(self):
        self.assertEqual(subprocess.run([work/"map508","--check"],timeout=2,capture_output=True).returncode,0)
        self.viewer(child="S")
        self.assertEqual(subprocess.run([work/"map508","--check"],timeout=2,capture_output=True).returncode,5)
        self.append(event(b"WINDOW"))
        wait(lambda: "SKIPPED" in state.read_text())
        self.assertEqual(sink.read_bytes(),b"")
        self.viewer()
        self.send(b"FULLSCREEN")

    def test_partial_and_unrelated(self):
        self.append(event(b"POPUP")+event(b"WINDOW",50000)+event(b"WINDOW",context=b"GEKIMapV"))
        msg=event(b"WINDOW")
        self.append(msg[:-10])
        time.sleep(.36)
        self.assertEqual(sink.read_bytes(),b"")
        self.append(msg[-10:]+msg)
        wait(lambda:sink.read_bytes()==msg)
        self.assertIn("sent=1",state.read_text())

    def test_no_wrong_path(self):
        sink.unlink()
        other=Path("tmp/other")
        other.touch()
        sink.symlink_to(other.resolve())
        self.append(event(b"WINDOW"))
        wait(lambda:"SKIPPED" in state.read_text())
        self.assertFalse(other.read_bytes())
        sink.unlink()
        self.append(event(b"FULLSCREEN"))
        wait(lambda:"rejected=2 " in state.read_text())
        self.assertFalse(sink.exists())

    def test_foreign_and_changed(self):
        rec=self.send(b"WINDOW")
        sink.write_bytes(b"X"*len(rec))
        self.append(event(b"FULLSCREEN"))
        wait(lambda:"SKIPPED" in state.read_text())
        self.assertEqual(sink.read_bytes(),b"X"*len(rec))

    def test_single_instance_disabled(self):
        self.assertEqual(subprocess.run([work/"map508"],timeout=2).returncode,3)
        (base/"DISABLED").touch()
        self.assertEqual(self.proc.wait(timeout=2),0)
        self.assertIn("STOPPED",state.read_text())

    def test_expiry_and_handoff(self):
        self.viewer(child="S")
        self.append(event(b"WINDOW"))
        time.sleep(.15)
        self.append(event(b"POPUP"))
        time.sleep(.2)
        self.viewer(pid=91)
        time.sleep(.3)
        self.assertEqual(sink.read_bytes(),b"")
        self.send(b"FULLSCREEN")

    def test_invalid_dlt(self):
        self.append(bytes(36))
        wait(lambda:"INVALID_INPUT" in state.read_text())
        self.assertFalse(sink.read_bytes())

    def test_viewer_version(self):
        (base/"config").write_bytes(b"changed")
        self.append(event(b"WINDOW"))
        self.assertEqual(self.proc.wait(timeout=2),0)
        self.assertFalse(sink.read_bytes())


if __name__=="__main__":
    unittest.main(verbosity=2)
