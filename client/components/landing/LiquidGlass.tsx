import { cn } from "@/lib/cn";

// The glass look of the site's buttons, drawn with plain paint: the tint, a
// soft sheen across the top, a bright rim where the edge faces the light and
// a shadow underneath. There is no backdrop-filter and no script, so a button
// costs what any other button costs. (It used to refract the page behind it
// with an SVG displacement map through backdrop-filter, which made Chrome
// re-filter every button on every scroll frame and was a main cause of
// scroll lag.)
//
// Drop inside any `relative isolate` button. It sits behind the label and
// takes the button's rounded corners. `tint` colours the glass.
export function LiquidGlass({ tint = "rgb(255 255 255 / 0.06)", className }: { tint?: string; className?: string }) {
  return (
    <span
      aria-hidden="true"
      className={cn("pointer-events-none absolute inset-0 -z-10 rounded-[inherit]", className)}
      style={{
        background: `linear-gradient(180deg, rgb(255 255 255 / 0.22) 0%, rgb(255 255 255 / 0.06) 45%, rgb(255 255 255 / 0) 55%, rgb(255 255 255 / 0.05) 100%), ${tint}`,
        boxShadow: [
          // Rim: brighter along the top left, where the light comes from.
          "inset 0 0 0 0.5px rgb(255 255 255 / 0.35)",
          "inset 1px 1px 0 -0.5px rgb(255 255 255 / 0.55)",
          // Light gathering in the lower bezel, like thick glass.
          "inset 0 -10px 18px -14px rgb(255 255 255 / 0.35)",
          "0 10px 26px -14px rgb(3 12 60 / 0.65)",
        ].join(", "),
      }}
    />
  );
}
