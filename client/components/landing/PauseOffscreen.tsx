"use client";

import { useEffect } from "react";
import { usePathname } from "next/navigation";

// Marks each top-level <section> that is off screen with data-offscreen, and
// globals.css pauses the endless CSS loops inside it (recording dots, level
// bars, carets, the call's speaker rings). Chrome keeps ticking an infinite
// animation even when nothing of it is visible, which kept the page busy at
// about 0.4 of a CPU core while it sat idle further down. A paused loop
// resumes where it stopped, so nothing visible changes. One-shot animations
// are left alone.
export function PauseOffscreen() {
  const pathname = usePathname();

  useEffect(() => {
    const sections = Array.from(document.querySelectorAll("section")).filter((s) => !s.parentElement?.closest("section"));
    const io = new IntersectionObserver((entries) => {
      for (const entry of entries) entry.target.toggleAttribute("data-offscreen", !entry.isIntersecting);
    });
    sections.forEach((s) => io.observe(s));
    return () => {
      io.disconnect();
      sections.forEach((s) => s.removeAttribute("data-offscreen"));
    };
  }, [pathname]);

  return null;
}
