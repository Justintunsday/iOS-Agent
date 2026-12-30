import ctypes
import lzma
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import orbit


def fixture():
    layers = []
    for x,y,w,h,z in [(0,0,.92,.92,.24),(-.32,.1,.18,.26,0),(.32,.1,.18,.26,0),(0,-.55,.55,.15,0)]:
        layers.append(dict(points=[[x-w,y,z],[x,y+h,z],[x+w,y,z],[x,y-h,z]],indices=[0,1,2,0,2,3]))
    return orbit.encode(dict(layers=layers, roughness=.5))


class Tests(unittest.TestCase):
    def test_plane(self):
        self.assertEqual(list(orbit.plane(orbit.Cursor(bytes([2,4,1,0,0,0])),3,2)), [1,3,2])

    def test_mesh(self):
        data = struct.pack('<8sIIIII', b'ORBITM05',3,3,2,0xff000000,0)+bytes(88)+bytes([0,2,2,0,0,0])
        self.assertEqual(orbit.mesh(data)[1], [0,1,2])
        for bad in (data[:-1], data+b'x', data[:-6]+bytes([6,0,0,0,0,0]), data[:8]+b'\xff'*4+data[12:]):
            with self.assertRaises(ValueError):
                orbit.mesh(bad)

    def test_blocks(self):
        packed = lzma.compress(b'abc')
        header = b'a'*64+struct.pack('<I',4)+orbit.digest(b'abc').encode()+struct.pack('<III',0,1,3)
        data = b'ORBAPPL1'+struct.pack('<I',len(header))+header+struct.pack('<I',len(packed))+packed
        self.assertEqual(orbit.blocks(data,'a'*64,['x']), {'x':b'abc'})
        for bad in (data[:-1],data+b'x',data[:80]+b'Z'+data[81:],data[:144]+b'\xff'*4+data[148:]):
            with self.assertRaises((ValueError,lzma.LZMAError)):
                orbit.blocks(bad,'a'*64,['x'])
        with self.assertRaises(ValueError):
            orbit.unpack(packed,2)

    def test_renderer(self):
        with tempfile.TemporaryDirectory() as root:
            lib = str(Path(root)/'test.so')
            subprocess.run(['cc','-std=c11','-Wall','-Werror','-O2','-shared','-fPIC',
                            str(Path(__file__).with_name('Portrait.c')),'-lm','-o',lib],check=True)
            draw = ctypes.CDLL(lib).tutu_project
            draw.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t]
            out = ctypes.create_string_buffer(384*384*4)
            def render(data):
                return draw(bytes(data),len(data),out,len(out))
            valid = fixture()
            self.assertEqual(render(valid),1)
            for bad in (valid[:16],valid[:-1],valid+b'x',valid[:24]+struct.pack('<f',float('nan'))+valid[28:],
                        valid[:72]+b'\xff\xff'+valid[74:], valid[:16]+b'\xff'*4+valid[20:]):
                self.assertEqual(render(bad),0)


if __name__ == '__main__':
    if sys.argv[1:2] == ['--fixture']:
        Path(sys.argv[2]).write_bytes(fixture())
    else:
        unittest.main()
