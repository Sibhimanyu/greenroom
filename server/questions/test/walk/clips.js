'use strict';
// Made-up videos of several shapes for the walks, drawn by ffmpeg into a folder of their own: a pale "screen" with a
// blue window on it and a moving block. Nothing of anybody's. {address: file}, or {} where there is no ffmpeg.
const fs = require('node:fs'), path = require('node:path'), os = require('node:os'), { execFileSync } = require('node:child_process');

const SHAPES = { wide: [1280, 720], four: [960, 720], tall: [720, 1280] };

function clips(seconds = 90) {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), 'walk-clips-'));
  process.on('exit', () => fs.rmSync(folder, { recursive: true, force: true }));
  const files = {};
  for (const [name, [w, h]] of Object.entries(SHAPES)) {
    const file = path.join(folder, name + '.mp4');
    const draw = 'drawbox=x=iw*0.08:y=ih*0.1:w=iw*0.7:h=ih*0.7:color=0x3B47C4:t=fill,drawbox=x=iw*0.14:y=ih*0.2:w=iw*0.4:h=ih*0.05:color=white:t=fill,drawbox=x=iw*0.74:y=ih*0.72:w=iw*0.2:h=ih*0.28:color=0x8A6A55:t=fill';
    try {
      execFileSync('nice', ['ffmpeg', '-v', 'error', '-y', '-f', 'lavfi', '-i', `color=c=0xF3F2EC:s=${w}x${h}:r=5:d=${seconds}`, '-vf', draw,
        '-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p', '-g', '10', '-movflags', '+faststart', file]);
    } catch (_) { return {}; }
    files['/made/' + name + '.mp4'] = file;
  }
  return files;
}
module.exports = { clips, SHAPES };
