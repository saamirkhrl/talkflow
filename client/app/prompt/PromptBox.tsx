"use client";

import { Check, Copy, Download } from "lucide-react";
import { useState } from "react";
import { cn } from "@/lib/cn";
import { LiquidGlass } from "@/components/landing/LiquidGlass";
import { buttonClass, GLASS_CORAL } from "@/components/landing/primitives";

// Copies text, with a fallback for browsers (in-app browsers such as
// Instagram's) where the Clipboard API is missing or refused.
async function copyText(text: string): Promise<boolean> {
  try {
    await navigator.clipboard.writeText(text);
    return true;
  } catch {
    const area = document.createElement("textarea");
    area.value = text;
    area.setAttribute("readonly", "");
    area.style.position = "fixed";
    area.style.opacity = "0";
    document.body.appendChild(area);
    area.select();
    const ok = document.execCommand("copy");
    document.body.removeChild(area);
    return ok;
  }
}

// The "Copy the prompt" button. Used at the top of the page, above the
// prompt box and below it, so nobody has to scroll to copy.
export function CopyPromptButton({ prompt, className }: { prompt: string; className?: string }) {
  const [copied, setCopied] = useState(false);

  const copy = async () => {
    const ok = await copyText(prompt);
    setCopied(ok);
    if (ok) setTimeout(() => setCopied(false), 2000);
  };

  return (
    <>
      <button type="button" onClick={copy} className={cn(buttonClass.primary, "h-12 cursor-pointer px-6 text-[16px]", className)}>
        <LiquidGlass tint={GLASS_CORAL} />
        {copied ? <Check size={18} aria-hidden="true" /> : <Copy size={18} aria-hidden="true" />}
        {copied ? "Copied" : "Copy the prompt"}
      </button>
      <span aria-live="polite" className="sr-only">
        {copied ? "Prompt copied to the clipboard" : ""}
      </span>
    </>
  );
}

// The prompt in a scrolling box, with Copy and Download buttons above it and
// a second Copy button below it.
export function PromptBox({ prompt }: { prompt: string }) {
  const download = () => {
    const url = URL.createObjectURL(new Blob([prompt], { type: "text/markdown;charset=utf-8" }));
    const link = document.createElement("a");
    link.href = url;
    link.download = "roblox-story-prompt.md";
    link.click();
    URL.revokeObjectURL(url);
  };

  return (
    <div className="mt-6">
      <div className="flex flex-wrap items-center gap-3">
        <CopyPromptButton prompt={prompt} />
        <button type="button" onClick={download} className={cn(buttonClass.secondary, "h-12 cursor-pointer px-5 text-[15px]")}>
          <LiquidGlass tint="rgb(7 28 102 / 0.32)" />
          <Download size={16} aria-hidden="true" />
          Download
        </button>
      </div>
      {/* Lenis drives the page scroll and would swallow the wheel here;
          data-lenis-prevent lets the box scroll itself. */}
      <pre
        data-lenis-prevent
        className="mt-5 max-h-[560px] overflow-auto overscroll-contain rounded-2xl border border-line bg-[rgb(4_16_70/0.55)] p-5 font-mono text-[13px] leading-[1.6] whitespace-pre-wrap text-white/90 [overflow-wrap:anywhere]"
      >
        {prompt}
      </pre>
      <div className="mt-5">
        <CopyPromptButton prompt={prompt} />
      </div>
    </div>
  );
}
