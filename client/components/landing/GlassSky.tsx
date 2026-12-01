// The blurred scene inside a `.glass` panel, on desktop. Place it as the first
// child of every `.glass` element.
//
// The panel must show the pre-blurred scene pinned to the window, exactly
// where the real scene is. As a `background-attachment: fixed` background that
// cost a full repaint of every visible panel on every scroll frame; here it is
// a fixed layer (the span's ::before) clipped to the panel's rounded shape, so
// the compositor only moves the clip while scrolling. See `.glass-sky` in
// globals.css. Scroll lag reported in issue #98.
export function GlassSky() {
  return <span aria-hidden="true" className="glass-sky" />;
}
