const assert = require('node:assert/strict');
const test = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const ts = require('typescript');
const src = fs.readFileSync(path.resolve(__dirname, '../entry/src/main/ets/common/util/PhotoCrop.ets'), 'utf8');
const code = ts.transpileModule(src, {compilerOptions: {module:ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020}}).outputText;
const api = {};
new Function('require', 'exports', code)(() => ({}), api);
const { CropBox } = api;

test('crop maintains visible ratio and bounds for square, wide and portrait frames', () => {
  for (const aspect of [0.25, 1, 4/3, 4]) for (const frame of [1, 360/800, 2]) {
    for (const zoom of [1, 2.2, 6]) for (const center of [-2, 0.5, 1.2]) {
      const box = CropBox.fit(aspect, frame, zoom, center, center);
      assert.ok(box.x >= 0 && box.y >= 0 && box.x + box.width <= 1 && box.y + box.height <= 1);
      assert.ok(Math.abs(aspect * box.width / box.height - frame) < 1e-9);
      assert.equal(Math.max(box.width, box.height), 1 / zoom);
      for (let i = 1; i <= 8; i++) {
        const r = box.region(i, 4031, 3023);
        assert.ok(r.x >= 0 && r.y >= 0 && r.x + r.size.width <= 4031 && r.y + r.size.height <= 3023);
      }
    }
  }
});

test('off-centre selection maps back through all eight EXIF orientations', () => {
  const box = new CropBox(0.1, 0.2, 0.3, 0.4);
  const origins = [[10,40],[60,40],[60,80],[10,80],[20,20],[20,120],[40,120],[40,20]];
  origins.forEach(([x,y], index) => {
    const size = index < 4 ? {width:30,height:80} : {width:40,height:60};
    assert.deepEqual(box.region(index + 1, 100, 200), { x, y, size });
  });
});

test('both photo pickers use the same crop dialog and video avoids the crop callback', () => {
  const home = fs.readFileSync(path.resolve(__dirname, '../entry/src/main/ets/pages/Home.ets'), 'utf8');
  assert.ok(home.includes('this.cropPhoto(uri, path, true, current)'));
  assert.ok(home.includes('this.cropPhoto(uri, path, false, () => this.pageVisible)'));
  assert.ok(home.includes('frame: avatar ? 1 : this.timetableViewportW / this.timetableViewportH'));
});
