// The same curve as knot.ts in the editor. The WebP renders stay in place
// for thumbnails and for visitors who never open the live desktop.
function trefoilRenderer(canvas, wireframe) {
  const gl = canvas.getContext('webgl2');
  if (!gl) return;
  const program = gl.createProgram();
  function shader(type, source) {
    const part = gl.createShader(type);
    gl.shaderSource(part, '#version 300 es\nprecision highp float;\n' + source);
    gl.compileShader(part);
    gl.attachShader(program, part);
    gl.deleteShader(part);
  }

  shader(gl.VERTEX_SHADER, `
    uniform mat3 rotation;
    out vec3 pos, normal;
    out vec2 uv;
    void main() {
      // Each pair of vertices connects adjacent rings of the tube.
      // The repeated vertex on the seam joins the strips.
      int pair = gl_VertexID / 2;
      uv = vec2(pair / 97 + gl_VertexID % 2, pair % 97) / vec2(384., 96.);
      float t = uv.x * 6.2831853;
      float v = uv.y * 6.2831853;
      vec3 center = vec3(sin(t) + 2.*sin(2.*t), 2.*cos(2.*t) - cos(t), -sin(3.*t));
      vec3 tangent = normalize(vec3(cos(t) + 4.*cos(2.*t), sin(t) - 4.*sin(2.*t), -3.*cos(3.*t)));
      vec3 side = normalize(vec3(tangent.y, -tangent.x, 0.));
      vec3 n = cos(v) * side + sin(v) * cross(tangent, side);
      normal = rotation * n;
      pos = rotation * (center + .61 * n);
      gl_Position = vec4((pos.xy - vec2(0., .18)) / 3.9, -.16*pos.z, 1. - pos.z / 20.);
    }`);
  shader(gl.FRAGMENT_SHADER, `
    in vec3 pos, normal;
    in vec2 uv;
    uniform bool wireframe;
    out vec4 color;
    void main() {
      vec3 n = normalize(normal);
      if (wireframe) {
        vec2 grid = uv * vec2(80., 20.);
        vec2 line = abs(fract(grid - .5) - .5) / max(vec2(.05), fwidth(grid));
        float edge = 1. - smoothstep(.18, 1., min(line.x, line.y));
        vec3 face = vec3(.14, .155, .19) * (.84 + n.y * .25);
        color = vec4(mix(face, vec3(1., .56, .14), edge), 1.);
        return;
      }

      // Iridescent coating and studio reflections in view space.
      vec3 view = normalize(vec3(0., 0., 20.) - pos);
      vec3 r = reflect(-view, n);
      float rim = 1. - clamp(dot(n, view), 0., 1.);
      float u = .5 + .11*pos.x + .042*pos.y + .16*r.x - .2*r.y;
      vec3 base = mix(vec3(.015,.25,.97), vec3(.08,1.,1.), smoothstep(-.2,.09,u));
      base = mix(base, vec3(.11,.2,1.), smoothstep(.09,.42,u));
      base = mix(base, vec3(.62,.15,1.), smoothstep(.39,.66,u));
      base = mix(base, vec3(1.,.22,.47), smoothstep(.68,.82,u));
      base = mix(base, vec3(1.,.69,.2), smoothstep(.84,1.,u));

      float key = max(0., dot(r, normalize(vec3(-.25,.84,.42))));
      float back = max(0., dot(r, normalize(vec3(.5,-.4,-.78))));
      float bounce = max(0., dot(r, normalize(vec3(.3,-.89,.12))));
      float light = .32 + .59*smoothstep(-.38,.68,r.y) + .3*max(r.z,0.);
      float stripe = sin(uv.y * 6.2831853 * 32.);
      float detail = 1. - smoothstep(0., .35, 32.*fwidth(uv.y));
      float horizon = r.y + .32*r.x;
      vec3 c = base * (.14 + .74*light) * (1. - .15*stripe*detail);
      c += vec3(.48,.54,.67) * smoothstep(.82,.93,horizon);
      c -= .3 * base * smoothstep(.72,.82,horizon);
      c += vec3(.67,.85,.96) * (.19 + .11*stripe*detail) * (1. - smoothstep(0.,.02,abs(horizon-.42)));
      c += .6 * base * (smoothstep(.95,.99,abs(r.z)) + pow(bounce,8.));
      c += vec3(.21,.29,.45) * pow(key,8.) + .36 * smoothstep(.92,.98,key);
      c += vec3(.7,.47,.86) * pow(back,9.);
      c += vec3(.7,.82,.95) * (.5 + .5*r.y) * rim * rim;
      c += vec3(.6,.7,.85) * smoothstep(.96,.995,abs(r.x));
      c += vec3(.85,.89,1.) * detail * (.15 + .09*light) * pow(max(0.,stripe),8.);
      color = vec4(c * (.68 * smoothstep(-2.2,.95,pos.z) + .46), 1.);
    }`);
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) {
    gl.deleteProgram(program);
    return;
  }
  gl.useProgram(program);
  gl.enable(gl.DEPTH_TEST);
  gl.uniform1i(gl.getUniformLocation(program, 'wireframe'), wireframe);
  const rotation = gl.getUniformLocation(program, 'rotation');
  return (x, y, z) => {
    const cx = Math.cos(x), sx = Math.sin(x);
    const cy = Math.cos(y), sy = Math.sin(y);
    const cz = Math.cos(z), sz = Math.sin(z);
    gl.uniformMatrix3fv(rotation, false, [
      cz*cy, sz*cy, -sy,
      cz*sy*sx - sz*cx, sz*sy*sx + cz*cx, cy*sx,
      cz*sy*cx + sz*sx, sz*sy*cx - cz*sx, cy*cx
    ]);
    gl.viewport(0, 0, canvas.width, canvas.height);
    gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 384 * 97 * 2);
  };
}

// Only render in response to input. No animation loop runs on an idle desktop.
function enableOrbit(shape) {
  const viewport = shape.parentElement;
  const wireframe = viewport.dataset.window === 'model';
  const canvas = document.createElement('canvas');
  const draw = trefoilRenderer(canvas, wireframe);
  if (!draw) return;

  const start = wireframe ? [.3, .15, -.2] : [.1, -.13, -.19];
  let [x, y, z] = start;
  let drag;
  let pending = false;
  function rotate(dx, dy) {
    x += dy;
    y += dx;
    if (pending) return;
    pending = true;
    requestAnimationFrame(() => {
      draw(x, y, z);
      pending = false;
    });
  }

  const button = document.createElement('button');
  button.setAttribute('aria-label', 'Rotate trefoil in ' + (wireframe ? 'Blender' : 'Safari'));
  button.setAttribute('aria-description', 'Drag or use the arrow keys to rotate. Home resets the view.');
  button.append(canvas);
  shape.append(button);
  viewport.removeAttribute('aria-hidden');
  // Match physical pixels so the fine lines stay sharp in small windows.
  function fit(width) {
    const size = Math.min(1152, Math.round(width * devicePixelRatio));
    if (!size || (canvas.width === size && canvas.height === size)) return;
    canvas.width = canvas.height = size;
    draw(x, y, z);
  }
  fit(button.clientWidth);
  const resize = new ResizeObserver(([entry]) => fit(entry.contentRect.width));
  resize.observe(button);
  canvas.addEventListener('webglcontextlost', () => {
    resize.disconnect();
    button.remove();
  });
  button.addEventListener('pointerdown', event => {
    if (!event.isPrimary || event.button !== 0) return;
    drag = { id: event.pointerId, x: event.clientX, y: event.clientY };
    button.setPointerCapture(event.pointerId);
  });
  button.addEventListener('pointermove', event => {
    if (event.pointerId !== drag?.id || !button.hasPointerCapture(event.pointerId)) return;
    const dx = event.clientX - drag.x, dy = event.clientY - drag.y;
    if (!drag.moved && Math.hypot(dx, dy) < 3) return;
    drag.moved = true;
    const scale = Math.PI / button.offsetWidth;
    rotate(dx * scale, dy * scale);
    drag.x = event.clientX;
    drag.y = event.clientY;
  });
  button.addEventListener('click', event => {
    if (!event.detail || !drag?.moved) rotate(.55, 0);
    drag = null;
  });
  button.addEventListener('keydown', event => {
    if (event.altKey || event.ctrlKey || event.metaKey) return;
    switch (event.key) {
      case 'ArrowLeft': rotate(-.18, 0); break;
      case 'ArrowRight': rotate(.18, 0); break;
      case 'ArrowDown': rotate(0, .18); break;
      case 'ArrowUp': rotate(0, -.18); break;
      case 'Home': [x, y, z] = start; rotate(0, 0); break;
      default: return;
    }
    event.preventDefault();
  });
}
