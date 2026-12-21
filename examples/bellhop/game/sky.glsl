// The pack writes each of these directly, together with the matching synth controllers.
extern float eclipse, rush, lift, bloom, peril, tide;
vec4 effect(vec4 c, Image tex, vec2 uv, vec2 pixel) {
  vec3 rgb = Texel(tex,uv).rgb;
  float y = uv.y;
  float lum = dot(rgb,vec3(.3,.55,.15));
  vec3 midnight = vec3(.048,.045,.20) + vec3(.25,.34,.55)*lum*lum
         + vec3(.1,.06,.06)*rgb.r + vec3(.12,.015,.08)*y;
  vec3 sky = mix(rgb,midnight,eclipse);
  sky += (rush-.4)*(rgb-vec3(lum))*.29;
  sky += lift*vec3(.047,.065,.095)*(1.-y*.66);
  sky += bloom*vec3(.17,.117,.042)*(.5+.5*lum);
  sky += (tide-.5)*vec3(.035,.009,.055)*(1.-y);
  float edge = length((uv-.5)*vec2(1.7,1.4));
  sky = mix(sky,sky*vec3(.92,.51,.76)+vec3(.115,.0,.02),peril*edge);
  return vec4(floor(clamp(sky,0.,1.)*63.+.5)/63.,1.);
}
