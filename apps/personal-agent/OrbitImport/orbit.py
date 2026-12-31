"""Local, read-only subset of the 0.24 Apple resource format. Never executes a bundle."""
import argparse
import hashlib
import json
import lzma
import math
import struct
from pathlib import Path


def check(ok):
    if not ok:
        raise ValueError("unsupported or damaged resource")


def digest(data):
    return hashlib.sha256(data).hexdigest()


def read(path, cap):
    check(path.is_file() and not path.is_symlink())
    with path.open('rb') as f:
        data = f.read(cap + 1)
    check(0 < len(data) <= cap)
    return data


class Cursor:
    def __init__(self, data):
        self.data = data
        self.pos = 0

    def take(self, n):
        check(0 <= n <= len(self.data) - self.pos)
        self.pos += n
        return self.data[self.pos-n:self.pos]

    def uint(self, size=4):
        return int.from_bytes(self.take(size), 'little')

    def done(self):
        check(self.pos == len(self.data))


def unpack(data, size):
    check(0 < size <= 2_000_000)
    decoder = lzma.LZMADecompressor(format=lzma.FORMAT_XZ, memlimit=32 << 20)
    result = decoder.decompress(data, max_length=size+1)
    check(decoder.eof and not decoder.unused_data and len(result) == size)
    return result


def inventory(desc, native, references):
    check((desc['sdkVersion'], desc['schemaVersion'], desc['resourceCompatibilityVersion']) == ('0.24.0', 2, 3))
    check(digest(native) == desc['manifest']['sha256'])
    r = Cursor(native)
    check(r.take(8) == b'ORBMNF4\0' and r.take(64).decode() == desc['revision'])
    check(r.take(64).decode() == desc['geometryRevision'])
    files = [x for x in desc['files'] if x['path'] not in ('meshes/manifest.json', 'native-resources.bin')]
    check(r.uint() == len(files) == 182)
    for f in files:
        check(r.take(r.uint()).decode() == f['path'] and r.uint(8) == f['size'])
        check(r.uint() == 64 and r.take(64).decode() == f['sha256'])
    r.done()
    check(files[-1]['path'] == 'reference-characters.json')
    check(files[-1]['sha256'] in (digest(references), digest(references+b'\n')))
    paths = [f['path'] for f in files[:-1]]
    check(len(set(paths)) == len(paths))
    return paths


def blocks(data, revision, paths):
    r = Cursor(data)
    check(r.take(8) == b'ORBAPPL1')
    end = 12 + r.uint()
    check(80 < end <= 65536 and r.take(64).decode() == revision and r.uint() == 4)
    groups = []
    total = count = 0
    while r.pos < end:
        h, flag, n = r.take(64).decode(), r.uint(), r.uint()
        check(0 < n <= 128 and count+n <= len(paths))
        sizes = [r.uint() for _ in range(n)]
        total += sum(sizes)
        check(min(sizes) > 0 and total <= 16 << 20)
        if flag:
            # One opaque entry has no standalone XZ stream. Never use it as a mesh.
            check((count, flag, sizes) == (23, 47, [90092]))
        groups.append((h, flag, sizes))
        count += n
    check(r.pos == end and count == len(paths))
    items = iter(paths)
    result = {}
    for h, flag, sizes in groups:
        if flag:
            next(items)
            continue
        raw = unpack(r.take(r.uint()), sum(sizes))
        check(digest(raw) == h)
        group = Cursor(raw)
        for size in sizes:
            key, payload = next(items), group.take(size)
            if key.endswith('.orbitfit'):
                check(payload[:8] == b'ORBPRST1' and payload[8:72].decode() == Path(key).stem)
                check(int.from_bytes(payload[136:140], 'little') == len(payload)-140)
                check(digest(payload[140:]) == payload[72:136].decode())
            result[key] = payload
    r.done()
    return result


def plane(r, n, width):
    check(width in (2, 4) and 0 < n <= 60000)
    data = r.take(n*width)
    acc = 0
    for i in range(n):
        word = int.from_bytes(data[i::n], 'little')
        acc = (acc + ((word >> 1) ^ -(word & 1))) % (1 << (8*width))
        yield acc


def mesh(data, with_normals=False):
    r = Cursor(data)
    check(r.take(8) in (b'ORBITM04', b'ORBITM05'))
    n, m = r.uint(), r.uint()
    check(3 <= n <= 10000 and 3 <= m <= 60000 and m % 3 == 0)
    check(r.take(12) == struct.pack('<III', 2, 0xff000000, 0))
    check(len(data) == 44 + n*24 + m*2)
    xyz = [struct.unpack('<%df' % n, struct.pack('<%dI' % n, *plane(r, n, 4))) for _ in range(3)]
    check(all(math.isfinite(x) and abs(x) <= 2 for row in xyz for x in row))
    attributes = [list(plane(r, n, 4)) for _ in range(3)]
    r.take(16)
    indices = list(plane(r, m, 2))
    check(max(indices) < n)
    r.done()
    points = list(zip(*xyz))
    if not with_normals:
        return points, indices
    normals = []
    for i, (u, v, w) in enumerate(zip(*attributes)):
        x, y = struct.unpack('<ff', struct.pack('<II', u, v))
        check(math.isfinite(x) and math.isfinite(y) and x*x+y*y < 1.001)
        if data[:8] == b'ORBITM05':
            # Inferred residual on the bit pattern of the positive unit-vector root.
            root = math.sqrt(max(0, 1-x*x-y*y))
            w = (w + struct.unpack('<I', struct.pack('<f', root))[0]) & 0xffffffff
        z = struct.unpack('<f', struct.pack('<I', w))[0]
        normals.append((x,y,z) if abs(x*x+y*y+z*z-1) < 0.001 else None)
    missing = {i for i, value in enumerate(normals) if value is None}
    check(len(missing) <= 8)
    if missing:
        sums = {i:[0.,0.,0.] for i in missing}
        for j in range(0,len(indices),3):
            tri = indices[j:j+3]
            if missing.isdisjoint(tri):
                continue
            a,b,c = [points[k] for k in tri]
            u,v = [[p[k]-a[k] for k in range(3)] for p in (b,c)]
            for i in missing.intersection(tri):
                for k in range(3):
                    sums[i][k] += u[k-2]*v[k-1]-u[k-1]*v[k-2]
        for i, value in sums.items():
            length = math.sqrt(sum(x*x for x in value))
            check(length > 1e-12)
            normals[i] = tuple(x/length for x in value)
    return points, indices, normals, sorted(missing)


def anchors(data, eye_counts=None):
    check(data[:8] == b'ORBFACE3' and struct.unpack_from('<II', data, 8) == (3, len(data)-80))
    check(digest(data[80:]) == data[16:80].decode() and len(data) >= 348)
    r = Cursor(data[80:])
    count = r.uint()
    check(0 < count <= 128)
    records = {}
    candidates = []
    for _ in range(count):
        key = r.take(64)
        check(key not in records and all(c in b'0123456789abcdef' for c in key))
        record = r.take(r.uint())
        check(len(record) >= 196)
        pair = []
        for offset in (32, 114):
            check(record[offset] == 1)
            values = struct.unpack_from('<12f',record,offset+1)
            check(all(math.isfinite(v) and abs(v) < 2 for v in values))
            check(values[3:] == (1,0,0,0,1,0,0,0,1))
            pair.append(values[:3])
        check(pair[0][0] < 0 < pair[1][0])
        records[key] = pair
        if eye_counts is not None:
            # A count followed by 22-byte part records. Match side and vertex
            # count instead of assuming lexicographic hashes encode expressions.
            parts = Cursor(record[196:])
            n = parts.uint()
            check(0 < n <= 8)
            signature = []
            for _ in range(n):
                side, kind, vertices, *values = struct.unpack('<BBI4f', parts.take(22))
                check(side < 2 and all(math.isfinite(v) for v in values))
                signature.append((side,kind,vertices))
            expected = [(0,5,eye_counts[0]), (1,5,eye_counts[1])]
            if len(eye_counts)==4:
                expected = [(i//2, (5,3)[i%2], count) for i,count in enumerate(eye_counts)]
            if len(eye_counts)==4 and signature == expected:
                # All matching records must agree exactly. The suffix is opaque.
                if pair not in candidates:
                    candidates.append(pair)
                continue
            if signature == expected and parts.take(4) == bytes([1,1,0,0]):
                parts.done()
                candidates.append(pair)
    r.done()
    if eye_counts is not None:
        check(len(candidates) == 1)
        return candidates[0]
    # Preserve the 1.2 fit for --legacy.
    return next(iter(records.values()))


def picker(data):
    r = Cursor(data)
    check(r.take(8) == b'ORBPICK1')
    size = r.uint()
    decoded = unpack(r.take(r.uint()), size)
    p = Cursor(decoded + data[r.pos:])
    header = p.uint()+4
    count = p.uint()
    check(count <= 2048)
    entries = {}
    for _ in range(count):
        key = p.take(p.uint()).decode()
        check(key not in entries)
        entries[key] = p.uint(8)
    check(p.pos == header)
    grid = None
    for name, length in entries.items():
        block = p.take(length)
        if name == 'grids/blossie/accessory/light.json':
            grid = json.loads(block)
    p.done()
    check(grid and grid['version'] == 1)
    layout = []
    for index, x, y in grid['entries']['blossie/accessory/bow/light']:
        check(0 <= index < len(grid['files']))
        _, w, h = grid['files'][index]
        check(all(type(k) is int and 0 <= k <= 512 for k in (x, y, w, h)) and min(w,h) > 0)
        layout.append((x+w/2, y+h/2, w))
    check(len(layout) == 2)
    return layout


def convert(root, pink_bow, legacy=False, double=False):
    source = root/'OrbitResources'
    desc = json.loads(read(source/'descriptor.json', 128000))
    refs = read(source/'reference-characters.json', 256000)
    paths = inventory(desc, read(source/'native-resources.bin', 128000), refs)
    files = blocks(read(source/'resources.orbitpack', 4 << 20), desc['revision'], paths)
    appearance = next(c['appearance'] for c in json.loads(refs)['characters'] if c['id'] == 'blossie')
    check((appearance['shape'], appearance['eyes'], appearance['color']) == ('blossie','oval','white'))
    material = appearance['model']['materials']['body']
    check(material['surface'] == 'fur' and 0 <= material['roughness'] <= 1)
    eye_counts = [len(mesh(files[f'meshes/balanced/eyes-oval-0-{i}.orbitmesh'])[0]) for i in range(2)]
    if double:
        check(pink_bow and not legacy)
        eye_counts = [len(mesh(files[f"meshes/balanced/eyes-double_highlights-{i}-0.orbitmesh"])[0]) for i in range(4)]
    pair = anchors(files['fitted/balanced/blossie.orbitfaces'], None if legacy else eye_counts)
    layers = []

    def add(name, role, x, y, scale):
        vertices, indices, normals, repaired = mesh(files['meshes/balanced/'+name+'.orbitmesh'], True)
        check(0 < scale <= 2)
        points = [[round(x+a*scale, 6), round(y+b*scale, 6), round(c*scale, 6)] for a,b,c in vertices]
        layers.append(dict(role=role, points=points, indices=indices, normals=normals, repaired=repaired))

    add('blossie', 'body', 0, 0, 1)
    highlights = []
    for i, (x,y,_) in enumerate(pair):
        name = f'eyes-double_highlights-{2*i}-0' if double else 'eyes-oval-0-'+str(i)
        vertices, _ = mesh(files['meshes/balanced/'+name+'.orbitmesh'])
        xs = [a[0] for a in vertices]
        add(name, 'eye', 0, y, x/((max(xs)+min(xs))/2))
        if double:
            highlights.append((f'eyes-double_highlights-{2*i+1}-0', 'highlight', 0, y, x/((max(xs)+min(xs))/2)))
    if pink_bow:
        (x,y,w),(u,v,s) = picker(read(root/'OrbitThumbnails/resources.orbitpack', 2 << 20))
        add('authored-accessories-bow-0-0', 'bow', 2*(u-x)/w, 2*(y-v)/w, s/w)
    for part in highlights:
        add(*part)
    check(0 <= material['reflectance'] <= 1)
    return dict(revision=desc["revision"], version=2, roughness=material['roughness'], reflectance=material['reflectance'],
                anchors=pair, layers=layers)


def encode(result):
    layers = result['layers']
    out = bytearray(struct.pack('<8sIf', b'TUTUM01\0', len(layers), result['roughness']))
    live = result.get('version') == 2
    if live:
        out[:8] = b'TUTUM02\0'
        out += struct.pack('<7f', result['reflectance'], *result['anchors'][0], *result['anchors'][1])
    for layer in layers:
        points, indices = layer['points'], layer['indices']
        out += struct.pack('<II', len(points), len(indices))
        for point in points:
            out += struct.pack('<3f', *point)
        if live:
            check(len(layer['normals']) == len(points))
            for normal in layer['normals']:
                out += struct.pack('<3f', *normal)
        out += struct.pack('<%dH' % len(indices), *indices)
    return out


if __name__ == '__main__':
    cli = argparse.ArgumentParser()
    cli.add_argument('bundle', type=Path)
    cli.add_argument('output', type=Path)
    cli.add_argument('--pink-bow', action='store_true', help='explicit local styling, not a profile lookup')
    cli.add_argument('--legacy', action='store_true', help='static 1.2 interchange')
    cli.add_argument('--double-highlights', action='store_true')
    args = cli.parse_args()
    result = convert(args.bundle, args.pink_bow, args.legacy, args.double_highlights)
    if args.legacy:
        result['version'] = 1
    with args.output.open('xb') as f:
        payload = encode(result)
        if args.double_highlights:
            import hashlib
            manifest = dict(schema='tutu.pack.v1', sdk='0.24.0', compatibility=3,
                            revision=result['revision'], length=len(payload), sha256=hashlib.sha256(payload).hexdigest(),
                            color='white', appearance=dict(shape='blossie', eyes='double_highlights', eyewear='none',
                            accessories=['bow'], accessory_colors={'bow':'pink'}, texture='classic_fur'))
            header = json.dumps(manifest, separators=(',',':')).encode()
            f.write(struct.pack('<8sI', b'TUTUPK1\0', len(header))+header)
        f.write(payload)
