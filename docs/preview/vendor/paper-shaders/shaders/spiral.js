/* * * * * * * * * * * * * * * * * * * * * * * * * * * *
 *                    Paper Shaders                    *
 *       https://github.com/paper-design/shaders       *
 * * * * * * * * * * * * * * * * * * * * * * * * * * * */

import {} from "../shader-sizing.js";
import { simplexNoise, declarePI, colorBandingFix } from "../shader-utils.js";
const spiralFragmentShader = `#version 300 es
precision mediump float;

uniform float u_time;

uniform vec4 u_colorBack;
uniform vec4 u_colorFront;
uniform float u_density;
uniform float u_distortion;
uniform float u_strokeWidth;
uniform float u_strokeCap;
uniform float u_strokeTaper;
uniform float u_noise;
uniform float u_noiseFrequency;
uniform float u_softness;

in vec2 v_patternUV;

out vec4 fragColor;

${declarePI}
${simplexNoise}

void main() {
  vec2 uv = 2. * v_patternUV;

  float t = u_time;
  float r = max(length(uv), 1e-6);
  float density = clamp(u_density, 0., 1.);
  float l = pow(r, density);
  float angle = atan(uv.y, uv.x) - t;
  float angleNormalised = angle / TWO_PI;

  if (u_noise > 0.) {
    angleNormalised += .125 * u_noise * snoise(16. * pow(u_noiseFrequency, 3.) * uv);
  }

  float offset = l + angleNormalised;
  offset -= u_distortion * (sin(4. * l - .5 * t) * cos(PI + l + .5 * t));
  float stripe = fract(offset);

  float shape = 2. * abs(stripe - .5);

  vec2 uvDx = dFdx(uv);
  vec2 uvDy = dFdy(uv);
  float rGrad = max(r, 1e-3);
  vec2 angleGrad = vec2(uv.x * uvDx.y - uv.y * uvDx.x, uv.x * uvDy.y - uv.y * uvDy.x) / rGrad / rGrad / TWO_PI;
  float smoothOffset = offset - angle / TWO_PI;
  vec2 offsetGrad = vec2(dFdx(smoothOffset), dFdy(smoothOffset)) + angleGrad;
  float fw = length(offsetGrad);
  float pixelSize = fw;
  float softness = u_softness;

  float cap = sqrt(sqrt(density)) * clamp(u_strokeCap, 0., 1.);
  if (cap > 0.) {
    float capDensity = max(density, 1e-3);
    float radialGrad = capDensity * l / r;
    float widthFix = radialGrad / length(vec2(radialGrad, 1. / (TWO_PI * r)));
    widthFix = mix(1., widthFix, sqrt(cap));
    float strokeDist = .5 * (1. - shape) * widthFix;
    float halfWidth = .5 * clamp(u_strokeWidth, 0., 1.);
    float capU = (1. - cap) * halfWidth;
    float capAngle = t - TWO_PI * (capU - u_distortion * sin(4. * capU - .5 * t) * cos(PI + capU + .5 * t));
    vec2 capCenter = pow(capU, 1. / capDensity) * vec2(cos(capAngle), sin(capAngle));
    float capDist = length(uv - capCenter) * max(capDensity * pow(.5, capDensity - 1.), 1.);
    float blend = max(cap * halfWidth, 1e-4);
    capDist += (1. - cap) * halfWidth;
    float h = clamp(.5 + .5 * (capDist - strokeDist) / blend, 0., 1.);
    float dist = mix(capDist, strokeDist, h) - blend * h * (1. - h);
    float capShape = 1. - 2. * dist;
    float distPixel = length(vec2(dFdx(dist), dFdy(dist)));
    float grow = step(shape, capShape);
    pixelSize = mix(pixelSize, mix(distPixel, fw * widthFix, step(1., h)), grow);
    vec2 capGrad = vec2(dFdx(capDist), dFdy(capDist));
    vec2 strokeGrad = widthFix * offsetGrad;
    float side = clamp(4. * sin(TWO_PI * stripe), -1., 1.);
    float blended = length(mix(capGrad, sign(side) * strokeGrad, h));
    float crossing = length(vec2((1. - h) * length(capGrad), h * length(strokeGrad)));
    softness *= mix(crossing, blended, abs(side) * (1. - smoothstep(.1, .5, u_softness))) / max(fw, 1e-5);
    shape = max(shape, capShape);
  }

  float minWidth = min(pixelSize, .5);
  float baseWidth = clamp(u_strokeWidth, minWidth, 1. - minWidth);
  float taper = clamp(u_strokeTaper, -1., 1.);
  float taperFactor = 1. - max(taper, 0.) * l - max(-taper, 0.) * (1. - l);
  float taperCut = .5 * minWidth / max(baseWidth, 1e-5);
  float taperPixel = max(fwidth(taperFactor), 1e-5);
  float taperSoftness = abs(taper) * u_softness;
  float taperEnd = clamp((taperFactor - taperCut + .5 * taperPixel) / (taperPixel + taperSoftness), 0., 1.);
  taperEnd = mix(taperEnd, taperEnd * taperEnd * (3. - 2. * taperEnd), taperSoftness / (taperSoftness + taperPixel));
  float strokeWidth = min(max(baseWidth * taperFactor, minWidth), 1.);
  float width = 1. - strokeWidth;

  float edge = clamp((shape - width + pixelSize + softness) / (2. * (pixelSize + softness)), 0., 1.);
  float res = mix(edge, edge * edge * (3. - 2. * edge), softness / (softness + pixelSize));
  res *= taperEnd;
  res = mix(res, 1., clamp(1. - width / max(pixelSize, 1e-4), 0., 1.));
  res = mix(res, clamp(u_strokeWidth, 0., 1.) * clamp(taperFactor, 0., 1.), smoothstep(.3, .7, fw));

  vec3 fgColor = u_colorFront.rgb * u_colorFront.a;
  float fgOpacity = u_colorFront.a;
  vec3 bgColor = u_colorBack.rgb * u_colorBack.a;
  float bgOpacity = u_colorBack.a;

  vec3 color = fgColor * res;
  float opacity = fgOpacity * res;

  vec3 colorLinear = pow(u_colorFront.rgb, vec3(2.2)) * opacity + pow(u_colorBack.rgb, vec3(2.2)) * bgOpacity * (1. - opacity);

  color += bgColor * (1. - opacity);
  opacity += bgOpacity * (1. - opacity);

  colorLinear = pow(colorLinear / max(opacity, 1e-4), vec3(1. / 2.2)) * opacity;
  color = mix(color, colorLinear, pixelSize / (pixelSize + softness));

  ${colorBandingFix}

  fragColor = vec4(color, opacity);
}
`;
export {
  spiralFragmentShader
};
