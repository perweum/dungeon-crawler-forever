/* LOCAL DEV TOOL - not shipped. A small viewer for world models extracted with extract_wmo.py.
 *
 * Model frame: x, y, z with z up (as in the client files). Drawn in three.js as (x, z, -y), so a top view with yaw 0 has local +y up on screen
 * and local +x to the right - the same orientation as the minimap-tile stitches.
 *
 * The camera is our own, not OrbitControls: it never collides with anything, the wheel carries on through walls (it pulls the orbit centre
 * along once the orbit distance is down to a minimum), and there are no angle limits except straight up / straight down.
 */
(function () {
  'use strict';
  const $ = (id) => document.getElementById(id);
  const stage = $('stage'), canvas = $('gl'), hud = $('hud'), msg = $('msg');

  const renderer = new THREE.WebGLRenderer({ canvas, antialias: true, alpha: true, preserveDrawingBuffer: true });
  renderer.outputEncoding = THREE.sRGBEncoding;
  renderer.setClearColor(0x000000, 0);
  const scene = new THREE.Scene();
  const root = new THREE.Group();
  scene.add(root);
  const ambientL = new THREE.AmbientLight(0xffffff, 0.6), sunL = new THREE.DirectionalLight(0xffffff, 1.0);
  scene.add(ambientL, sunL, sunL.target); // used in the shaded mode only; the sun follows the camera
  const clipTop = new THREE.Plane(new THREE.Vector3(0, -1, 0), 1e9), clipBottom = new THREE.Plane(new THREE.Vector3(0, 1, 0), 1e9);
  renderer.clippingPlanes = [clipTop, clipBottom];
  let zLo = 0, zHi = 1; // model height range (for the cut sliders)

  const FOV = 40; // vertical, degrees
  const persp = new THREE.PerspectiveCamera(FOV, 1, 0.3, 400000);
  const ortho = new THREE.OrthographicCamera(-1, 1, 1, -1, -400000, 400000); // near is negative: nothing behind the camera plane is cut off
  let cam = persp;
  let orthoOn = false;
  const view = { yaw: 0, pitch: 0.9, dist: 1000, target: new THREE.Vector3() };
  const MIN_DIST = 2, WALK = 30, MAX_DIST = 600000, HALF_PI = Math.PI / 2;
  let W = 1, H = 1, dirty = true;
  let untouched = true; // until the user moves the camera, a window resize re-fits the view

  let model = null, modelName = '';
  const groupObjs = []; // { g, obj, box, meshes }
  const matCache = new Map();
  const texCache = new Map();
  const texLoader = new THREE.TextureLoader();
  let pendingTex = 0; const texWaiters = [];
  const texturesReady = () => new Promise((res) => { if (!pendingTex) res(); else texWaiters.push(res); });

  // ------------------------------------------------------------------ camera
  const tmpE = new THREE.Euler(0, 0, 0, 'YXZ');
  function camDir() { tmpE.set(-view.pitch, view.yaw, 0, 'YXZ'); return new THREE.Vector3(0, 0, -1).applyEuler(tmpE); }

  // aspect and zoom k (k < 1 = a centred crop, used by the picture export) can be overridden
  function applyCamera(asp, k) {
    asp = asp || W / H; k = k || 1;
    const e = new THREE.Euler(-view.pitch, view.yaw, 0, 'YXZ');
    const dir = new THREE.Vector3(0, 0, -1).applyEuler(e);
    cam = orthoOn ? ortho : persp;
    cam.rotation.copy(e);
    cam.position.copy(view.target).addScaledVector(dir, -view.dist);
    const th = Math.tan(FOV * Math.PI / 360);
    if (orthoOn) {
      const h = view.dist * th * k;
      ortho.top = h; ortho.bottom = -h; ortho.left = -h * asp; ortho.right = h * asp;
      ortho.updateProjectionMatrix();
    } else {
      persp.aspect = asp;
      persp.fov = 2 * Math.atan(th * k) * 180 / Math.PI;
      persp.updateProjectionMatrix();
    }
    cam.updateMatrixWorld(true);
    const rt = new THREE.Vector3(1, 0, 0).applyEuler(e), up = new THREE.Vector3(0, 1, 0).applyEuler(e); // light from the upper left of the view
    sunL.position.copy(view.target).addScaledVector(dir, -1).addScaledVector(rt, -0.45).addScaledVector(up, 0.6).multiplyScalar(1);
    sunL.position.sub(view.target).normalize().multiplyScalar(1000).add(view.target);
    sunL.target.position.copy(view.target); sunL.target.updateMatrixWorld();
    dirty = true;
  }

  function visibleBox() {
    const b = new THREE.Box3();
    groupObjs.forEach((go) => { if (go.obj.visible) b.union(go.box); });
    if (b.isEmpty()) b.set(new THREE.Vector3(-50, -50, -50), new THREE.Vector3(50, 50, 50));
    return b;
  }

  function fitDist(box, top) {
    const size = box.getSize(new THREE.Vector3());
    const th = Math.tan(FOV * Math.PI / 360);
    if (top) {
      const need = Math.max(size.z / 2, size.x / 2 / (W / H)) * 1.06;
      return Math.max(MIN_DIST, need / th);
    }
    // perspective: the smallest distance at which all 8 corners of the box are inside the picture (binary search), for the current angles
    const e = new THREE.Euler(-view.pitch, view.yaw, 0, 'YXZ');
    const fwd = new THREE.Vector3(0, 0, -1).applyEuler(e), right = new THREE.Vector3(1, 0, 0).applyEuler(e), up = new THREE.Vector3(0, 1, 0).applyEuler(e);
    const c = box.getCenter(new THREE.Vector3()), asp = W / H;
    const corners = [];
    for (let i = 0; i < 8; i++) corners.push(new THREE.Vector3(i & 1 ? box.max.x : box.min.x, i & 2 ? box.max.y : box.min.y, i & 4 ? box.max.z : box.min.z));
    const fits = (d) => {
      const p = c.clone().addScaledVector(fwd, -d);
      return corners.every((q) => {
        const v = q.clone().sub(p), z = v.dot(fwd);
        return z > 0.5 && Math.abs(v.dot(right)) <= z * th * asp * 0.96 && Math.abs(v.dot(up)) <= z * th * 0.96;
      });
    };
    let lo = MIN_DIST, hi = 400000;
    for (let i = 0; i < 50; i++) { const mid = (lo + hi) / 2; if (fits(mid)) hi = mid; else lo = mid; }
    return hi;
  }

  function resetView() { // the default camera: perspective, looking down at an angle, everything that is visible in frame
    const box = visibleBox();
    orthoOn = false;
    view.yaw = 0; view.pitch = 0.9;
    view.target.copy(box.getCenter(new THREE.Vector3()));
    view.dist = fitDist(box, false);
    syncButtons(); untouched = true; applyCamera();
  }
  function topView() {
    const box = visibleBox();
    orthoOn = true;
    view.yaw = 0; view.pitch = HALF_PI;
    view.target.copy(box.getCenter(new THREE.Vector3()));
    view.dist = fitDist(box, true);
    syncButtons(); untouched = 'top'; applyCamera();
  }
  function frameVisible() {
    const box = visibleBox();
    view.target.copy(box.getCenter(new THREE.Vector3()));
    view.dist = fitDist(box, orthoOn && Math.abs(view.pitch - HALF_PI) < 0.01);
    applyCamera();
  }
  function toggleProj() {
    orthoOn = !orthoOn; syncButtons(); applyCamera();
  }
  function syncButtons() { $('proj').textContent = orthoOn ? 'Orthographic' : 'Perspective'; }

  const raycaster = new THREE.Raycaster();
  const ndc = new THREE.Vector2();
  const plane = new THREE.Plane();
  function setRay(clientX, clientY) {
    const r = canvas.getBoundingClientRect();
    ndc.set(((clientX - r.left) / r.width) * 2 - 1, -((clientY - r.top) / r.height) * 2 + 1);
    raycaster.setFromCamera(ndc, cam);
  }

  // zoom towards the point under the cursor; once the orbit distance is at its minimum the camera walks on forward (through whatever is there)
  function zoomAt(clientX, clientY, factor) {
    setRay(clientX, clientY);
    const dir = camDir();
    plane.setFromNormalAndCoplanarPoint(dir, view.target);
    const P = new THREE.Vector3();
    if (!raycaster.ray.intersectPlane(plane, P)) P.copy(view.target);
    let nd = view.dist * factor, f = factor, walk = 0;
    if (nd < MIN_DIST) {
      f = Math.min(1, MIN_DIST / view.dist);
      nd = MIN_DIST;
      walk = view.dist * (f - factor);
      if (view.dist <= MIN_DIST * 1.001) walk = WALK * (1 - factor); // already at the minimum: walk on at a steady pace (not slower the closer we are)
    }
    nd = Math.min(nd, MAX_DIST);
    if (factor > 1) f = nd / view.dist;
    view.target.addScaledVector(P.sub(view.target), 1 - f);
    if (walk > 0) view.target.addScaledVector(dir, walk);
    view.dist = nd;
    applyCamera();
  }

  function panBy(dx, dy) {
    const e = new THREE.Euler(-view.pitch, view.yaw, 0, 'YXZ');
    const right = new THREE.Vector3(1, 0, 0).applyEuler(e), up = new THREE.Vector3(0, 1, 0).applyEuler(e);
    const upp = 2 * view.dist * Math.tan(FOV * Math.PI / 360) / H; // world units per screen pixel at the orbit centre
    view.target.addScaledVector(right, -dx * upp).addScaledVector(up, dy * upp);
    applyCamera();
  }

  // ------------------------------------------------------------------ input
  let drag = null;
  canvas.addEventListener('contextmenu', (e) => e.preventDefault());
  canvas.addEventListener('pointerdown', (e) => {
    canvas.focus(); untouched = false;
    canvas.setPointerCapture(e.pointerId);
    drag = { id: e.pointerId, x: e.clientX, y: e.clientY, mode: (e.button === 2 || e.button === 1 || e.shiftKey) ? 'pan' : 'rotate' };
  });
  canvas.addEventListener('pointermove', (e) => {
    if (drag && drag.id === e.pointerId) {
      const dx = e.clientX - drag.x, dy = e.clientY - drag.y;
      drag.x = e.clientX; drag.y = e.clientY;
      if (drag.mode === 'pan') panBy(dx, dy);
      else {
        view.yaw -= dx * 0.005;
        view.pitch = Math.max(-HALF_PI, Math.min(HALF_PI, view.pitch + dy * 0.005));
        applyCamera();
      }
    } else hover(e.clientX, e.clientY);
  });
  const endDrag = (e) => { if (drag && drag.id === e.pointerId) drag = null; };
  canvas.addEventListener('pointerup', endDrag);
  canvas.addEventListener('pointercancel', endDrag);
  canvas.addEventListener('wheel', (e) => {
    e.preventDefault(); untouched = false;
    const unit = e.deltaMode === 1 ? 16 : 1;
    const k = (e.ctrlKey ? 0.012 : 0.0016) * (e.altKey ? 0.3 : 1);
    zoomAt(e.clientX, e.clientY, Math.exp(e.deltaY * unit * k));
  }, { passive: false });
  canvas.addEventListener('dblclick', (e) => { // orbit around the surface point that was clicked
    const hit = pick(e.clientX, e.clientY);
    if (hit) { view.target.copy(hit.point); applyCamera(); }
  });

  const keys = new Set();
  window.addEventListener('keydown', (e) => {
    const tag = (e.target && e.target.tagName) || '';
    if (tag === 'INPUT' || tag === 'SELECT' || tag === 'TEXTAREA') return;
    const k = e.key.toLowerCase();
    if (e.metaKey || e.ctrlKey) return;
    if ('wasdqe'.indexOf(k) >= 0 && k.length === 1) untouched = false;
    if (k === 'r' || k === 'home') { resetView(); e.preventDefault(); }
    else if (k === 't') topView();
    else if (k === 'p') toggleProj();
    else if (k === 'f') frameVisible();
    else if ('wasdqe'.indexOf(k) >= 0 && k.length === 1) { keys.add(k); e.preventDefault(); }
    keys.shift = e.shiftKey;
  });
  window.addEventListener('keyup', (e) => { keys.delete(e.key.toLowerCase()); keys.shift = e.shiftKey; });
  window.addEventListener('blur', () => keys.clear());

  let last = performance.now();
  function tick(now) {
    const dt = Math.min(0.1, (now - last) / 1000); last = now;
    if (keys.size) {
      const dir = camDir();
      const right = new THREE.Vector3(1, 0, 0).applyEuler(new THREE.Euler(-view.pitch, view.yaw, 0, 'YXZ'));
      const sp = Math.max(view.dist, 30) * 0.9 * dt * (keys.shift ? 3 : 1);
      if (keys.has('w')) view.target.addScaledVector(dir, sp);
      if (keys.has('s')) view.target.addScaledVector(dir, -sp);
      if (keys.has('d')) view.target.addScaledVector(right, sp);
      if (keys.has('a')) view.target.addScaledVector(right, -sp);
      if (keys.has('e')) view.target.y += sp;
      if (keys.has('q')) view.target.y -= sp;
      applyCamera();
    }
    if (dirty) { dirty = false; renderer.render(scene, cam); updateHud(); }
    requestAnimationFrame(tick);
  }

  // ------------------------------------------------------------------ picking / hud
  function pick(clientX, clientY) {
    setRay(clientX, clientY);
    const targets = [];
    groupObjs.forEach((go) => { if (go.obj.visible) go.meshes.forEach((m) => { if (m.visible) targets.push(m); }); });
    const hits = raycaster.intersectObjects(targets, false);
    return hits.length ? hits[0] : null;
  }
  let hoverTimer = 0, hoverText = '';
  function hover(cx, cy) {
    const now = performance.now();
    if (now - hoverTimer < 120) return;
    hoverTimer = now;
    const hit = pick(cx, cy);
    const t = hit ? `under cursor: x ${hit.point.x.toFixed(0)}  y ${(-hit.point.z).toFixed(0)}  z ${hit.point.y.toFixed(0)}` : '';
    if (t !== hoverText) { hoverText = t; updateHud(); }
  }
  function updateHud() {
    const deg = (r) => (r * 180 / Math.PI).toFixed(0);
    const t = view.target;
    hud.textContent = `${orthoOn ? 'ortho' : 'persp'}  yaw ${deg(view.yaw)}  pitch ${deg(view.pitch)}  dist ${view.dist.toFixed(0)}  centre x ${t.x.toFixed(0)} y ${(-t.z).toFixed(0)} z ${t.y.toFixed(0)}` + (hoverText ? '   |   ' + hoverText : '');
  }

  // ------------------------------------------------------------------ model
  function b64(s) {
    const bin = atob(s), u = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) u[i] = bin.charCodeAt(i);
    return u.buffer;
  }

  function getTex(id, flags) {
    const clampS = !!(flags & 0x40), clampT = !!(flags & 0x80);
    const key = id + ':' + clampS + clampT;
    if (texCache.has(key)) return texCache.get(key);
    pendingTex++;
    const done = () => { pendingTex--; dirty = true; if (!pendingTex) texWaiters.splice(0).forEach((f) => f()); };
    const t = texLoader.load(`models/${modelName}/tex/${id}.png`, done, undefined, done);
    t.flipY = false;
    t.encoding = THREE.sRGBEncoding;
    t.wrapS = clampS ? THREE.ClampToEdgeWrapping : THREE.RepeatWrapping;
    t.wrapT = clampT ? THREE.ClampToEdgeWrapping : THREE.RepeatWrapping;
    t.anisotropy = Math.min(8, renderer.capabilities.getMaxAnisotropy());
    texCache.set(key, t);
    return t;
  }

  function getMaterial(idx, kind) {
    const key = idx + ':' + kind;
    if (matCache.has(key)) return matCache.get(key);
    const d = model.materials[idx];
    const opts = { side: THREE.DoubleSide };
    const m = kind === 'lambert' ? new THREE.MeshLambertMaterial(opts) : new THREE.MeshBasicMaterial(opts);
    if (d.tex) m.map = getTex(d.tex, d.flags);
    if (d.blend === 1) m.alphaTest = 0.5;
    else if (d.blend >= 2 && d.blend <= 7) {
      m.transparent = true; m.depthWrite = false;
      if (d.blend === 3 || d.blend === 7) m.blending = THREE.AdditiveBlending;
    }
    m.userData.blend = d.blend;
    matCache.set(key, m);
    return m;
  }

  function clearModel() {
    groupObjs.forEach((go) => {
      go.obj.traverse((o) => { if (o.geometry) o.geometry.dispose(); });
      root.remove(go.obj);
    });
    groupObjs.length = 0;
    matCache.forEach((m) => m.dispose());
    matCache.clear();
    texCache.forEach((t) => t.dispose());
    texCache.clear();
  }

  async function loadModel(name) {
    msg.style.display = 'flex'; msg.textContent = 'Loading ' + name + ' ...';
    clearModel();
    modelName = name;
    let m;
    try { m = await (await fetch(`models/${name}/model.json`)).json(); }
    catch (e) { msg.textContent = 'Could not load models/' + name + '/model.json'; return; }
    model = m;
    const list = $('groups'); list.innerHTML = '';
    m.groups.forEach((g, gi) => {
      const pos = new Float32Array(b64(g.pos));
      for (let i = 0; i < pos.length; i += 3) { const y = pos[i + 1], z = pos[i + 2]; pos[i + 1] = z; pos[i + 2] = -y; } // (x, y, z) -> (x, z, -y)
      const posA = new THREE.BufferAttribute(pos, 3);
      const uvA = g.uv ? new THREE.BufferAttribute(new Float32Array(b64(g.uv)), 2) : new THREE.BufferAttribute(new Float32Array(g.n * 2), 2);
      const col = new Float32Array(g.n * 3).fill(1);
      if (g.col) { const u = new Uint8Array(b64(g.col)); for (let i = 0; i < g.n; i++) { col[i * 3] = u[i * 4] / 255; col[i * 3 + 1] = u[i * 4 + 1] / 255; col[i * 3 + 2] = u[i * 4 + 2] / 255; } }
      const colOrig = col.slice();
      const colA = new THREE.BufferAttribute(col, 3);
      let nrmA = null;
      if (g.nrm) { const nn = new Float32Array(b64(g.nrm)); for (let i = 0; i < nn.length; i += 3) { const y = nn[i + 1], z = nn[i + 2]; nn[i + 1] = z; nn[i + 2] = -y; } nrmA = new THREE.BufferAttribute(nn, 3); }
      const obj = new THREE.Group(); obj.name = 'g' + g.i;
      const meshes = [];
      g.batches.forEach((b) => {
        const geo = new THREE.BufferGeometry();
        geo.setAttribute('position', posA); geo.setAttribute('uv', uvA); geo.setAttribute('color', colA);
        if (nrmA) geo.setAttribute('normal', nrmA);
        geo.setIndex(new THREE.BufferAttribute(new Uint16Array(b64(b.i)), 1));
        const mesh = new THREE.Mesh(geo, getMaterial(b.m, 'basic'));
        mesh.userData.mat = b.m;
        meshes.push(mesh); obj.add(mesh);
      });
      root.add(obj);
      const box = new THREE.Box3().setFromBufferAttribute(posA);
      groupObjs.push({ g, obj, box, meshes, colA, colOrig, hasNormals: !!nrmA });

      const row = document.createElement('label');
      const cb = document.createElement('input'); cb.type = 'checkbox'; cb.checked = true;
      cb.addEventListener('change', () => { obj.visible = cb.checked; dirty = true; });
      const txt = document.createElement('span');
      txt.textContent = `g${g.i}${g.name ? ' ' + g.name : ''} (${g.tris} tris, z ${Math.round(g.bbox[2])}..${Math.round(g.bbox[5])})`;
      txt.title = txt.textContent;
      const solo = document.createElement('button'); solo.className = 'solo'; solo.textContent = 'solo'; solo.title = 'show only this part';
      solo.addEventListener('click', (ev) => {
        ev.preventDefault();
        groupObjs.forEach((o, k) => { o.obj.visible = (o === groupObjs[gi]); list.children[k].querySelector('input').checked = o.obj.visible; });
        dirty = true;
      });
      row.append(cb, txt, solo);
      list.appendChild(row);
    });
    setupCutRange();
    updateLook();
    msg.style.display = 'none';
    resetView();
    document.title = (m.label || name) + ' - local model viewer';
  }

  function updateCut() {
    const hi = parseFloat($('zmax').value), lo = parseFloat($('zmin').value);
    $('zmaxv').textContent = hi >= zHi ? 'no cut' : Math.round(hi);
    $('zminv').textContent = lo <= zLo ? 'no cut' : Math.round(lo);
    clipTop.constant = hi >= zHi ? 1e9 : hi;      // keeps y <= hi
    clipBottom.constant = lo <= zLo ? 1e9 : -lo;  // keeps y >= lo
    dirty = true;
  }
  function setupCutRange() {
    let lo = Infinity, hi = -Infinity;
    groupObjs.forEach((go) => { lo = Math.min(lo, go.box.min.y); hi = Math.max(hi, go.box.max.y); });
    zLo = Math.floor(lo); zHi = Math.ceil(hi);
    ['zmax', 'zmin'].forEach((id) => { $(id).min = zLo; $(id).max = zHi; });
    $('zmax').value = zHi; $('zmin').value = zLo;
    updateCut();
  }

  function updateLook() {
    let mode = $('vcol').value;
    if (mode === '0') mode = 'flat'; else if (mode === '1' || mode === '2') mode = 'baked'; // old URLs
    const br = parseFloat($('bright').value), lift = parseFloat($('lift').value), tr = $('transp').checked;
    const side = $('faces').value === 'front' ? THREE.FrontSide : THREE.DoubleSide;
    const shaded = mode === 'shaded' && groupObjs.every((g) => g.hasNormals);
    ambientL.visible = sunL.visible = shaded;
    ambientL.intensity = lift;                       // flat floors come out at about 1.0 in total: ambient + sun * cos(angle)
    sunL.intensity = 0.8 * (1 - lift * 0.5);
    groupObjs.forEach((go) => {
      if (mode === 'baked') { // the game's vertex colours (x2), lifted by the ambient slider
        const a = go.colA.array, o = go.colOrig;
        for (let i = 0; i < a.length; i++) a[i] = Math.min(1, lift * 0.8 + o[i] * 2);
        go.colA.needsUpdate = true;
      }
      go.meshes.forEach((me) => {
        const m = getMaterial(me.userData.mat, shaded ? 'lambert' : 'basic');
        if (me.material !== m) me.material = m;
        const vc = mode === 'baked' && !shaded;
        if (m.vertexColors !== vc) { m.vertexColors = vc; m.needsUpdate = true; }
        if (m.side !== side) { m.side = side; m.needsUpdate = true; }
        m.color.setRGB(br, br, br);
        me.visible = tr || !(m.userData.blend >= 2);
      });
    });
    dirty = true;
  }

  // ------------------------------------------------------------------ export
  function bgColor() {
    const c = { dark: 0x101a2e, black: 0x000000, grey: 0x6b7078, light: 0xe8e8e8, checker: 0x8a8f99 }[$('bg').value];
    return new THREE.Color(c);
  }
  // the dashed frame in the window = exactly what the saved picture contains
  function exportGeometry() {
    const [sw, sh] = $('size').value.split('x').map(Number);
    if (!sw) return { w: Math.round(W), h: Math.round(H), k: 1, guide: null };
    const ae = sw / sh;
    let gh = Math.min(H, W / ae);
    const gw = gh * ae;
    return { w: sw, h: sh, k: gh / H, guide: { w: gw, h: gh } };
  }
  function updateGuide() {
    const g = exportGeometry().guide, fr = $('frame');
    if (!g) { fr.style.display = 'none'; return; }
    fr.style.display = 'block';
    fr.style.width = g.w + 'px'; fr.style.height = g.h + 'px';
    fr.style.left = ((W - g.w) / 2) + 'px'; fr.style.top = ((H - g.h) / 2) + 'px';
    $('frameLabel').textContent = `picture ${exportGeometry().w} x ${exportGeometry().h}`;
  }

  function download(blob, name) {
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob); a.download = name;
    document.body.appendChild(a); a.click(); a.remove();
    setTimeout(() => URL.revokeObjectURL(a.href), 4000);
  }

  async function savePng(testCb) {
    if (!model) return;
    await texturesReady(); // a picture taken while textures are still arriving would come out black
    const ex = exportGeometry(), transparent = $('alpha').checked;
    const pr = renderer.getPixelRatio();
    renderer.setPixelRatio(1);
    renderer.setSize(ex.w, ex.h, false);
    renderer.setClearColor(bgColor(), transparent ? 0 : 1);
    applyCamera(ex.w / ex.h, ex.k);
    renderer.render(scene, cam);
    const blob = await new Promise((res) => canvas.toBlob(res, 'image/png'));
    const stamp = new Date().toISOString().replace(/[-:T]/g, '').slice(0, 14);
    const base = `${modelName}_${stamp}`;
    if (testCb) { testCb(blob, ex); }
    else if (blob) download(blob, base + '.png');
    if ($('sidecar').checked && !testCb) {
      const t = view.target, th = Math.tan(FOV * Math.PI / 360) * ex.k;
      const info = {
        model: modelName, label: model.label, wmoFile: model.wmoFile, wmoId: model.wmoId, build: model.build,
        picture: { width: ex.w, height: ex.h, transparent },
        camera: { projection: orthoOn ? 'orthographic' : 'perspective', yawDeg: view.yaw * 180 / Math.PI, pitchDeg: view.pitch * 180 / Math.PI, dist: view.dist,
                  fovDeg: orthoOn ? null : 2 * Math.atan(th) * 180 / Math.PI, centerLocal: { x: t.x, y: -t.z, z: t.y } },
        visibleGroups: groupObjs.filter((o) => o.obj.visible).map((o) => o.g.i),
        faces: $('faces').value, cutAboveZ: parseFloat($('zmax').value) >= zHi ? null : parseFloat($('zmax').value), cutBelowZ: parseFloat($('zmin').value) <= zLo ? null : parseFloat($('zmin').value),
      };
      if (orthoOn && Math.abs(view.pitch - HALF_PI) < 0.01 && Math.abs(view.yaw) < 0.01) { // an exact top view: pixel <-> model coordinates
        const hh = view.dist * th, hw = hh * ex.w / ex.h;
        info.topView = { xMin: t.x - hw, xMax: t.x + hw, yMin: -t.z - hh, yMax: -t.z + hh, note: 'pixel (px, py) = model x = xMin + px/width*(xMax-xMin), y = yMax - py/height*(yMax-yMin)' };
      }
      download(new Blob([JSON.stringify(info, null, 2)], { type: 'application/json' }), base + '.json');
    }
    renderer.setPixelRatio(pr);
    renderer.setClearColor(0x000000, 0);
    resize();
  }

  // ------------------------------------------------------------------ setup
  function resize() {
    W = Math.max(1, stage.clientWidth); H = Math.max(1, stage.clientHeight);
    renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
    renderer.setSize(W, H, false);
    if (model && untouched === true) resetView(); else if (model && untouched === 'top') topView(); else applyCamera();
    updateGuide();
  }
  new ResizeObserver(resize).observe(stage);

  $('reset').addEventListener('click', resetView);
  $('reset2').addEventListener('click', resetView);
  $('top').addEventListener('click', topView);
  $('proj').addEventListener('click', toggleProj);
  $('save').addEventListener('click', savePng);
  $('all').addEventListener('click', () => { groupObjs.forEach((o, k) => { o.obj.visible = true; $('groups').children[k].querySelector('input').checked = true; }); dirty = true; });
  $('none').addEventListener('click', () => { groupObjs.forEach((o, k) => { o.obj.visible = false; $('groups').children[k].querySelector('input').checked = false; }); dirty = true; });
  ['vcol', 'bright', 'lift', 'transp', 'faces'].forEach((id) => $(id).addEventListener('input', updateLook));
  ['zmax', 'zmin'].forEach((id) => $(id).addEventListener('input', updateCut));
  $('nocut').addEventListener('click', () => { $('zmax').value = zHi; $('zmin').value = zLo; updateCut(); });
  $('bg').addEventListener('change', () => { stage.className = 'bg-' + $('bg').value; });
  $('size').addEventListener('change', updateGuide);
  $('model').addEventListener('change', () => loadModel($('model').value));

  window.__viewer = { view, zoomAt, panBy, resetView, topView, applyCamera, savePng, pick, MIN_DIST, size: () => [W, H], isOrtho: () => orthoOn }; // (used by the headless checks)

  (async function init() {
    let idx = [];
    try { idx = await (await fetch('models/index.json')).json(); } catch (e) { /* none yet */ }
    if (!idx.length) { msg.textContent = 'No models yet. Run tools/viewer/extract_wmo.py (see the header of that file), then reload.'; return; }
    idx.forEach((m) => { const o = document.createElement('option'); o.value = m.name; o.textContent = m.label; $('model').appendChild(o); });
    resize();
    // optional deep link: ?model=<name>&groups=0,1,3&view=top|persp&bg=black
    const q = new URLSearchParams(location.search);
    const start = idx.find((m) => m.name === q.get('model')) || idx[0];
    $('model').value = start.name;
    await loadModel(start.name);
    if (q.get('faces')) $('faces').value = q.get('faces');
    if (q.get('zmax')) $('zmax').value = q.get('zmax');
    if (q.get('zmin')) $('zmin').value = q.get('zmin');
    updateCut();
    if (q.get('vcol')) $('vcol').value = ({ '0': 'flat', '1': 'baked', '2': 'baked' })[q.get('vcol')] || q.get('vcol');
    if (q.get('bright')) $('bright').value = q.get('bright');
    if (q.get('lift')) $('lift').value = q.get('lift');
    updateLook();
    if (q.get('bg')) { $('bg').value = q.get('bg'); stage.className = 'bg-' + q.get('bg'); }
    if (q.get('groups') !== null) {
      const on = new Set(q.get('groups').split(',').filter((x) => x !== '').map(Number));
      groupObjs.forEach((o, k) => { o.obj.visible = on.has(o.g.i); $('groups').children[k].querySelector('input').checked = o.obj.visible; });
    }
    if (q.get('view') === 'top') topView(); else resetView();
    if (q.get('demo') === 'events') { // headless check of the real pointer / wheel handlers
      await texturesReady();
      const r = canvas.getBoundingClientRect(), cx = r.left + r.width / 2, cy = r.top + r.height / 2, out = [];
      const ev = (type, o) => canvas.dispatchEvent(new PointerEvent(type, Object.assign({ bubbles: true, pointerId: 1, clientX: cx, clientY: cy }, o)));
      canvas.setPointerCapture = () => {};
      const y0 = view.yaw, p0 = view.pitch;
      ev('pointerdown', { button: 0 }); ev('pointermove', { clientX: cx + 100, clientY: cy + 40, button: 0 }); ev('pointerup', {});
      out.push('rotate dyaw=' + ((view.yaw - y0) * 57.3).toFixed(0) + ' dpitch=' + ((view.pitch - p0) * 57.3).toFixed(0));
      const t0 = view.target.clone();
      ev('pointerdown', { button: 2 }); ev('pointermove', { clientX: cx + 60, clientY: cy, button: 2 }); ev('pointerup', {});
      out.push('pan moved=' + view.target.distanceTo(t0).toFixed(0));
      view.pitch = -1.2; applyCamera(); out.push('below the model pitch=' + (view.pitch * 57.3).toFixed(0));
      view.pitch = Math.PI; view.pitch = Math.max(-Math.PI / 2, Math.min(Math.PI / 2, view.pitch)); out.push('pitch clamp=' + (view.pitch * 57.3).toFixed(0));
      resetView();
      let hx = null;
      for (let gx = -4; gx <= 4 && !hx; gx++) for (let gy = -2; gy <= 2 && !hx; gy++) { const x = cx + gx * 80, y = cy + gy * 60; if (pick(x, y)) hx = [x, y]; }
      const c0 = view.target.clone();
      if (hx) canvas.dispatchEvent(new MouseEvent('dblclick', { bubbles: true, clientX: hx[0], clientY: hx[1] }));
      out.push('dblclick hit=' + !!hx + ' retargeted=' + (view.target.distanceTo(c0) > 1));
      $('size').value = '1536x1024'; $('alpha').checked = true; resetView();
      savePng(async (blob, ex) => {
        const bmp = await createImageBitmap(blob); const c = document.createElement('canvas'); c.width = bmp.width; c.height = bmp.height;
        const g = c.getContext('2d'); g.drawImage(bmp, 0, 0); const px = g.getImageData(2, 2, 1, 1).data, mid = g.getImageData(bmp.width / 2 | 0, bmp.height / 2 | 0, 1, 1).data;
        const all = g.getImageData(0, 0, bmp.width, bmp.height).data; let filled = 0; for (let i = 3; i < all.length; i += 4) if (all[i] > 0) filled++;
        out.push(`export ${bmp.width}x${bmp.height} cornerAlpha=${px[3]} filled=${(100 * filled / (all.length / 4)).toFixed(0)}%`);
        document.title = 'EV ' + out.join(' | ');
        if (q.get('show')) { const im = document.createElement('img'); im.src = URL.createObjectURL(blob);
          im.style.cssText = 'position:fixed;left:0;top:0;width:100%;height:100%;object-fit:contain;z-index:99;background:repeating-conic-gradient(#888 0% 25%,#bbb 0% 50%) 50%/24px 24px'; document.body.appendChild(im); }
      });
    }
    if (q.get('demo') === 'through') { // headless check: zoom in at the centre of the window 400 times; the camera must carry on through the model
      const r = canvas.getBoundingClientRect(), cx = r.left + r.width / 2, cy = r.top + r.height / 2;
      const start = view.target.clone();
      for (let i = 0; i < 400; i++) zoomAt(cx, cy, 0.95);
      const moved = view.target.distanceTo(start);
      document.title = `THROUGH dist=${view.dist.toFixed(2)} moved=${moved.toFixed(0)}`;
    }
    requestAnimationFrame(tick);
  })();
})();
