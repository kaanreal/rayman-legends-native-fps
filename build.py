import hashlib
import itertools
import json
import pathlib
import struct
import zipfile

import pefile
from menu_scene import FPS_LABEL_ID, SCENE_PATH, add_fps_row, lookup_scene
import sys

VERSION = "1.0.0"

w = pathlib.Path(__file__).resolve().parent
clean = pathlib.Path(sys.argv[1]).read_bytes()
stock_hash = hashlib.sha256(clean).hexdigest()
if stock_hash != "c321765187a4143f6d923e40b162a3c55f279b215f41514360f7a84a8bd2afa5":
    raise ValueError("This executable does not match the supported Ubisoft Connect build")

b = bytearray(clean)
# Fixed-step render loop and windowed VSync setup in the verified PC executable.
for offset, replacement in [(7107, 'e97bed2b00'), (2885955, '57bf03000000d945e8518bced91c24e84947d4ff8bcee8f245d4ff4f75e85fe97112d4ff'), (9493811, '31c090'), (9502585, '31c990'), (9503348, 'ba010000009090909090909090909090'), (9503390, 'e905e200'), (9503395, '90'), (9503486, '3b45f8'), (9503495, '909090909090909090'), (9561256, '8b86e40f00008b108d4df0516a0050ff522085c07907c745f83c00000033c9898e9c100000e9d21dffff')]:
    code_bytes = bytes.fromhex(replacement)
    b[offset:offset + len(code_bytes)] = code_bytes
p=pefile.PE(data=bytes(b))
obj=(w/'twirl.obj').read_bytes()
for n in range(struct.unpack_from('<H',obj,2)[0]):
 h=20+n*40
 if obj[h:h+5]==b'.text' or obj[h:h+5]==b'_TEXT':
  size,off=struct.unpack_from('<II',obj,h+16)
  assert struct.unpack_from('<H',obj,h+32)[0]==0
  code=bytearray(obj[off:off+size]);break
else:raise RuntimeError('missing code')
r=p.OPTIONAL_HEADER.SizeOfImage
def i32(x):return struct.pack('<i',x)
def jump(pos,to):return b'\xe9'+i32(to-pos-5)
def hook(a,old,target):
 off=p.get_offset_from_rva(a-0x400000); old=bytes.fromhex(old)
 assert b[off:off+len(old)]==old
 assert not any(a-0x400000<=e.rva<a-0x400000+len(old) for block in p.DIRECTORY_ENTRY_BASERELOC for e in block.entries)
 b[off:off+len(old)]=jump(a,0x400000+r+target)+b'\x90'*(len(old)-5)
hook(0x6c1544,'bf03000000',code.index(b'RATE')+4)
hook(0x6c1549,'d945e8518bced91c24',0)
hook(0xd082d6,'6a048d8d60ffffff',code.index(b'PROJ')+4)
hook(0xd0836d,'6a0481c6e00d0000',code.index(b'WRLD')+4)
hook(0xd0f907,'53518d4f10',code.index(b'VERT')+4)
hook(4680254,'83ec0cd9542408',code.index(b'ENT1')+4)
hook(4680490,'83ec0cd95c2408',code.index(b'ENT2')+4)
hook(4680278,'8b078b901c030000',code.index(b'EXT1')+4)
hook(4680514,'8b168b821c030000',code.index(b'EXT2')+4)
hook(0x458825,'518bc4c7008155f3cc',code.index(b'FTXT')+4)
hook(0x459efc,'3d2c642ad1',code.index(b'FEVT')+4)
hook(0x4568ec,'81384c7a01d9',code.index(b'FCAN')+4)
hook(0x456882,'8138744a6dc0',code.index(b'FACT')+4)
hook(0x456978,'8138744a6dc0',code.index(b'PACT')+4)
hook(0x4569e8,'81384c7a01d9',code.index(b'PCAN')+4)
hook(0x4d21fd,'8138744a6dc0',code.index(b'A4DT')+4)
hook(0xb22790,'8138744a6dc0',code.index(b'AB2T')+4)
hook(0x4d222b,'81384c7a01d9',code.index(b'C4DT')+4)
hook(0xb227b0,'81384c7a01d9',code.index(b'CB2T')+4)
hook(0x45a073,'8b4e043bcb',code.index(b'FSAV')+4)
for marker,target in [(0x11,0x6c1552),(0x22,0xd082de),(0x33,0xd08375),(0x44,0xd0f90c),(85, 4680261),(86, 4680497),(87, 4680286),(88, 4680522),(89,0x6c1549),(96,0x45882e),(97,0x459f01),(98,0x45a070),(99,0x45a078),(100,0x456888),(101,0x45697e),(102,0x4568f2),(103,0x4569ee),(104,0x4d2203),(105,0xb22796),(106,0x4d2231),(107,0xb227b6)]:
 off=code.index(bytes([marker])*4);assert code[off-1]==0xe9
 code[off:off+4]=i32(target-(0x400000+r+off+4))
align=lambda x,s:(x+s-1)//s*s
raw=align(len(b),512); disk=align(len(code),512)
b.extend(bytes(raw-len(b))+code+bytes(disk-len(code)))
sec=p.sections[-1].get_file_offset()+40
def section(off,name,vsize,rva,sz,ptr,flags):
 assert not any(b[off:off+40])
 struct.pack_into('<8sIIIIIIHHI',b,off,name,vsize,rva,sz,ptr,0,0,0,0,flags)
section(sec,b'.motion',len(code),r,disk,raw,0x60000020)
assert len(code) <= 4096
vsize=0x15b3000
section(sec+40,b'.poses',vsize,r+4096,0,0,0xc0000080)
struct.pack_into('<H',b,p.FILE_HEADER.get_field_absolute_offset('NumberOfSections'),7)
struct.pack_into('<I',b,p.OPTIONAL_HEADER.get_field_absolute_offset('SizeOfImage'),r+4096+align(vsize,4096))
struct.pack_into('<II',b,p.OPTIONAL_HEADER.DATA_DIRECTORY[4].get_file_offset(),0,0)
offset = 0x910258
assert b[offset] == 22
b[offset] = 0

target = bytes(b)
changed = (i for i, value in enumerate(target) if i >= len(clean) or clean[i] != value)
runs = []
for _, group in itertools.groupby(changed, key=lambda i, index=itertools.count(): i - next(index)):
    start, *rest = group
    end = rest[-1] + 1 if rest else start + 1
    runs.append((start, target[start:end]))

rebuilt = bytearray(clean)
for offset, data in runs:
    assert offset <= len(rebuilt)
    rebuilt[offset:offset + len(data)] = data
assert bytes(rebuilt) == target

out = w / 'dist'
out.mkdir(exist_ok=True)
delta = b'DELTA\0' + struct.pack('<q', len(runs))
delta += b''.join(struct.pack('<qq', offset, len(data)) + data for offset, data in runs)
scene_source = pathlib.Path(sys.argv[2])
if scene_source.suffix.lower() == '.ipk':
    with scene_source.open('rb') as bundle:
        _, _, _, scene = lookup_scene(bundle)
else:
    scene = scene_source.read_bytes()
options_scene = add_fps_row(scene)
with zipfile.ZipFile(out / f'Rayman-Legends-Native-FPS-RCP-{VERSION}.zip', 'w', zipfile.ZIP_DEFLATED) as archive:
    archive.writestr('metadata.jsonc', json.dumps({
        'id': 'RaymanLegends.Patch.NativeFPS',
        'games': ['RaymanLegends_Win32'],
        'format': 1,
        'archives': [{'id': 'UBIART_IPK', 'path': 'Bundle_PC.ipk'}],
        'name': 'Native FPS',
        'version': VERSION,
        'description': (
            'Choose a frame rate in Options. Select Accept to apply and save. '
            f'Ubisoft Connect clean executable SHA-256: {stock_hash}.'
        ),
    }, indent=2))
    archive.writestr('deltas/Rayman Legends.exe.delta', delta)
    archive.writestr('files/added_files/Bundle_PC.ipk/' + SCENE_PATH, options_scene)
    for locale in ('en-US', 'fr-FR', 'ja-JP', 'de-DE', 'es-ES', 'it-IT',
                   'pl-PL', 'ru-RU', 'nl-NL', 'da-DK', 'nb-NO', 'sv-SE', 'fi-FI', 'pt-BR'):
        archive.writestr(f'ubiart-loc/{locale}.txt', f'{FPS_LABEL_ID}=Frame Rate\n')
print(f'Patched executable SHA-256: {hashlib.sha256(target).hexdigest()}')
