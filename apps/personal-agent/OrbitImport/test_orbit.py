import ctypes
import lzma
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import orbit


def fixture(live=False):
    layers = []
    for x,y,w,h,z in [(0,0,.92,.92,.24),(-.32,.1,.18,.26,0),(.32,.1,.18,.26,0),(0,-.55,.55,.15,0)]:
        layers.append(dict(points=[[x-w,y,z],[x,y+h,z],[x+w,y,z],[x,y-h,z]],indices=[0,1,2,0,2,3]))
    if live:
        for layer in layers:
            layer['normals'] = [[0,0,1]]*4
        return orbit.encode(dict(version=2, layers=layers, roughness=.85, reflectance=.42,
                                 anchors=[[-.32,.1,.5],[.32,.1,.5]]))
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

    def test_live(self):
        with tempfile.TemporaryDirectory() as root:
            lib = str(Path(root)/'live.so')
            subprocess.run(['cc','-std=c11','-Wall','-Werror','-O2','-shared','-fPIC',
                            str(Path(__file__).with_name('Live.c')),'-lm','-o',lib],check=True)
            draw = ctypes.CDLL(lib).tutu_frame
            draw.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t,
                             ctypes.c_double, ctypes.c_int, ctypes.c_double]
            out = ctypes.create_string_buffer(256*256*4)
            valid = fixture(True)
            def render(t, activity=0, tap=-1):
                self.assertEqual(draw(bytes(valid),len(valid),out,len(out),t,activity,tap),1)
                return out.raw
            rest = render(0)
            self.assertEqual(rest, render(0))
            self.assertNotEqual(rest, render(.7))
            self.assertNotEqual(rest, render(0,0,.15))
            self.assertNotEqual(render(.5), render(.5,1))
            self.assertNotEqual(render(.5), render(.5,2))
            def eyes(frame):
                return sum(a == 255 and r < 50 for r,a in zip(frame[::4],frame[3::4]))
            self.assertLess(eyes(render(2.4)),eyes(rest)*.2)
            for data in (valid[:-1],valid+b'x',fixture(),valid[:8],valid[:16]+struct.pack('<f',float('nan'))+valid[20:],
                         valid[:100]+bytes(12)+valid[112:],valid[:148]+b'\xff\xff'+valid[150:]):
                self.assertEqual(draw(bytes(data),len(data),out,len(out),0,0,-1),0)

    def test_face_directory(self):
        record = bytearray(196)
        for pos, x in [(32,-.24),(114,.24)]:
            struct.pack_into('<B12f',record,pos,1,x,0,.6,1,0,0,0,1,0,0,0,1)
        record += struct.pack('<I',2)
        for side in (0,1):
            record += struct.pack('<BBI4f',side,5,42,1,1,0,0)
        record += bytes([1,1,0,0])
        body = struct.pack('<I64sI',1,b'a'*64,len(record))+record
        data = struct.pack('<8sII64s',b'ORBFACE3',3,len(body),orbit.digest(body).encode())+body
        self.assertAlmostEqual(orbit.anchors(data)[1][0],.24)
        self.assertAlmostEqual(orbit.anchors(data,[42,42])[0][0],-.24)
        with self.assertRaises(ValueError):
            orbit.anchors(data,[42,43])
        with self.assertRaises(ValueError):
            orbit.anchors(data[:-1])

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
        Path(sys.argv[2]).write_bytes(fixture(True))
    else:
        unittest.main()
