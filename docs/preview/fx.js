// Paper Shaders (Apache-2.0, https://shaders.paper.design): a slow green gradient
// behind the cloud section and a ribbed-glass streak over the room photos.
import { ShaderMount, meshGradientFragmentShader, flutedGlassFragmentShader, getShaderColorFromString, ShaderFitOptions } from './vendor/paper-shaders/index.js';

const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
const small = matchMedia('(max-width: 899px)').matches;
const maxPx = small ? 900 * 900 : 1920 * 1200;
const sizing = (fit) => ({ u_fit: ShaderFitOptions[fit], u_scale: 1, u_rotation: 0, u_offsetX: 0, u_offsetY: 0, u_originX: .5, u_originY: .5, u_worldWidth: 0, u_worldHeight: 0 });

function gradient(el) {
  const colors = ['#f7f1e6', '#e7cfa0', '#8fbf72', '#f0e2cc', '#4f8f52', '#d49a64'];
  try {
    new ShaderMount(el, meshGradientFragmentShader, {
      u_colors: colors.map(getShaderColorFromString), u_colorsCount: colors.length,
      u_distortion: .85, u_swirl: .25, u_grainMixer: 0, u_grainOverlay: .12, ...sizing('none'),
    }, undefined, still ? 0 : .12, 0, 1, maxPx);
    el.classList.add('fx-on');
  } catch (e) { /* no WebGL: the CSS gradient stays */ }
}

function glass(slot) {
  const img = slot.querySelector('img');
  if (!img) return;
  const go = () => {
    try {
      new ShaderMount(slot, flutedGlassFragmentShader, {
        u_image: img, u_colorBack: getShaderColorFromString('#00000000'),
        u_colorShadow: getShaderColorFromString('#0b1f12'), u_colorHighlight: getShaderColorFromString('#fff6df'),
        u_size: .18, u_shadows: .08, u_angle: 90, u_stretch: 0, u_shape: 2, u_distortion: .55,
        u_highlights: .04, u_distortionShape: 5, u_shift: 0, u_blur: .6, u_edges: .25,
        u_marginLeft: 0, u_marginRight: 0, u_marginTop: 0, u_marginBottom: 0,
        u_grainMixer: .06, u_grainOverlay: .08, ...sizing('cover'),
      }, undefined, 0, 0, 1, maxPx, ['u_image']);
      slot.classList.add('fx-on');
    } catch (e) { /* keep the plain photo */ }
  };
  if (img.complete && img.naturalWidth) go(); else img.addEventListener('load', go, { once: true });
}

const io = new IntersectionObserver((list) => {
  for (const it of list) {
    if (!it.isIntersecting) continue;
    io.unobserve(it.target);
    it.target.matches('.fx-grad') ? gradient(it.target) : glass(it.target);
  }
}, { rootMargin: '300px 0px' });
document.querySelectorAll('.fx-grad, .slot[data-fx]').forEach((el) => io.observe(el));
