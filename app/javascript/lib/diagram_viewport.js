// SVG viewBox navigation keeps diagram content inside its Markdown container.
export function attachDiagramViewport(viewport, svg, labels) {
  const original = svg.viewBox.baseVal
  const bounds = { x: original.x, y: original.y, width: original.width, height: original.height }
  if (!(bounds.width > 0 && bounds.height > 0)) return { destroy() {} }
  const template = document.querySelector("body > template[data-markdown-diagram-controls]")
  if (!template) return { destroy() {} }

  let camera = { ...bounds }
  let zoom = 1
  let gesture
  const pointers = new Map()
  const events = new AbortController()
  const listen = (node, name, callback, options = {}) =>
    node.addEventListener(name, callback, { ...options, signal: events.signal })
  const clamp = (value) => Math.min(16, Math.max(0.25, value))
  svg.style.width = "100%"
  svg.style.height = "100%"
  svg.setAttribute("preserveAspectRatio", "xMidYMid meet")

  const toolbar = template.content.firstElementChild.cloneNode(true)
  const status = toolbar.querySelector("[data-diagram-zoom]")

  function update() {
    svg.setAttribute("viewBox", `${camera.x} ${camera.y} ${camera.width} ${camera.height}`)
    status.textContent = `${Math.round(zoom * 100)}%`
  }

  function zoomTo(value, anchor = { x: camera.x + camera.width / 2, y: camera.y + camera.height / 2 }) {
    const next = clamp(value)
    const ratio = zoom / next
    camera = {
      x: anchor.x - (anchor.x - camera.x) * ratio,
      y: anchor.y - (anchor.y - camera.y) * ratio,
      width: bounds.width / next,
      height: bounds.height / next,
    }
    zoom = next
    update()
  }

  function reset() {
    zoom = 1
    camera = { ...bounds }
    update()
  }

  for (const button of toolbar.querySelectorAll("[data-diagram-action]")) {
    listen(button, "click", () => {
      if (button.dataset.diagramAction === "zoom-in") zoomTo(zoom * 1.25)
      else if (button.dataset.diagramAction === "zoom-out") zoomTo(zoom / 1.25)
      else reset()
    })
  }
  viewport.append(toolbar)
  viewport.title = labels.hint
  viewport.setAttribute("aria-description", labels.hint)

  function localPoint(point, matrix = svg.getScreenCTM()?.inverse()) {
    return matrix ? new DOMPoint(point.x, point.y).matrixTransform(matrix) : null
  }

  function startGesture() {
    const points = [...pointers.values()]
    const inverse = svg.getScreenCTM()?.inverse()
    if (!points.length || !inverse) {
      gesture = null
      return
    }
    const center =
      points.length > 1 ? { x: (points[0].x + points[1].x) / 2, y: (points[0].y + points[1].y) / 2 } : points[0]
    gesture = {
      inverse,
      camera: { ...camera },
      zoom,
      anchor: localPoint(center, inverse),
      distance: points.length > 1 ? Math.hypot(points[0].x - points[1].x, points[0].y - points[1].y) : 0,
    }
  }

  listen(viewport, "pointerdown", (event) => {
    if (toolbar.contains(event.target)) return
    if (event.pointerType === "mouse" && event.button !== 0) return
    if (pointers.size >= 2) return
    event.preventDefault()
    viewport.focus({ preventScroll: true })
    pointers.set(event.pointerId, { x: event.clientX, y: event.clientY })
    viewport.setPointerCapture(event.pointerId)
    viewport.classList.add("is-panning")
    startGesture()
  })
  listen(viewport, "pointermove", (event) => {
    if (!pointers.has(event.pointerId) || !gesture) return
    pointers.set(event.pointerId, { x: event.clientX, y: event.clientY })
    const points = [...pointers.values()]
    const center =
      points.length > 1 ? { x: (points[0].x + points[1].x) / 2, y: (points[0].y + points[1].y) / 2 } : points[0]
    const position = localPoint(center, gesture.inverse)
    const distance = points.length > 1 ? Math.hypot(points[0].x - points[1].x, points[0].y - points[1].y) : 0
    zoom = gesture.distance > 0 ? clamp((gesture.zoom * distance) / gesture.distance) : gesture.zoom
    const ratio = gesture.zoom / zoom
    camera = {
      x: gesture.anchor.x - (position.x - gesture.camera.x) * ratio,
      y: gesture.anchor.y - (position.y - gesture.camera.y) * ratio,
      width: bounds.width / zoom,
      height: bounds.height / zoom,
    }
    update()
  })
  function endPointer(event) {
    pointers.delete(event.pointerId)
    if (viewport.hasPointerCapture(event.pointerId)) viewport.releasePointerCapture(event.pointerId)
    viewport.classList.toggle("is-panning", pointers.size > 0)
    startGesture()
  }
  for (const event of ["pointerup", "pointercancel", "lostpointercapture"]) listen(viewport, event, endPointer)
  listen(
    viewport,
    "wheel",
    (event) => {
      // Ordinary scrolling still scrolls the document; modified scrolling zooms.
      if (!event.ctrlKey && !event.metaKey) return
      const anchor = localPoint({ x: event.clientX, y: event.clientY })
      if (!anchor) return
      event.preventDefault()
      const delta = event.deltaY * (event.deltaMode === 1 ? 16 : event.deltaMode === 2 ? viewport.clientHeight : 1)
      zoomTo(zoom * Math.exp(-Math.max(-100, Math.min(100, delta)) * 0.01), anchor)
    },
    { passive: false }
  )
  listen(viewport, "dblclick", (event) => {
    if (!toolbar.contains(event.target)) reset()
  })
  listen(viewport, "keydown", (event) => {
    if (toolbar.contains(event.target)) return
    if (event.ctrlKey || event.metaKey || event.altKey) return
    if (["+", "="].includes(event.key)) zoomTo(zoom * 1.25)
    else if (event.key === "-") zoomTo(zoom / 1.25)
    else if (["0", "Home"].includes(event.key)) reset()
    else if (["ArrowLeft", "ArrowRight", "ArrowUp", "ArrowDown"].includes(event.key)) {
      if (event.key === "ArrowLeft") camera.x -= camera.width * 0.1
      if (event.key === "ArrowRight") camera.x += camera.width * 0.1
      if (event.key === "ArrowUp") camera.y -= camera.height * 0.1
      if (event.key === "ArrowDown") camera.y += camera.height * 0.1
      update()
    } else return
    event.preventDefault()
  })

  const resize = new ResizeObserver(() => {
    const width = viewport.clientWidth
    if (width > 0) viewport.style.height = `${Math.min(480, Math.max(200, (width * bounds.height) / bounds.width))}px`
  })
  resize.observe(viewport)
  update()

  return {
    destroy() {
      events.abort()
      resize.disconnect()
      for (const pointer of pointers.keys())
        if (viewport.hasPointerCapture(pointer)) viewport.releasePointerCapture(pointer)
      pointers.clear()
      toolbar.remove()
    },
  }
}
