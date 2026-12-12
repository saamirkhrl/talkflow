import { readFileSync } from "node:fs";
import path from "node:path";
import type { Metadata } from "next";
import { AppIcon } from "@/components/brand/Logo";
import { DownloadCta } from "@/components/landing/DownloadCta";
import { GlassSky } from "@/components/landing/GlassSky";
import { PROSE } from "@/components/legal/LegalPage";
import { pageMetadata } from "@/lib/seo";
import { PromptBox } from "./PromptBox";

// talkflow.live/prompt: the free Roblox story prompt, linked from Instagram.
// Unlisted on purpose: not in the footer, the guides list or the sitemap, and
// marked noindex. The prompt text lives in roblox-prompt.md next to this file
// and is read once at build time (the page is static).

const PATH = "/prompt";

const PROMPT = readFileSync(path.join(process.cwd(), "app/prompt/roblox-prompt.md"), "utf8");

export const metadata: Metadata = {
  ...pageMetadata({
    title: "Free prompt: Roblox story videos made by Claude",
    description:
      "Paste one prompt into Claude Code and it sets up Blender, builds the characters and town from code, writes the story, voices it and hands you a finished vertical video.",
    path: PATH,
  }),
  robots: { index: false, follow: true },
};

export default function PromptPage() {
  return (
    <>
      <main className="px-3 pt-28 sm:px-4 sm:pt-32">
        <article
          className={`glass mx-auto max-w-[860px] px-[clamp(24px,6vw,80px)] py-[clamp(40px,6vw,72px)] text-[17px] leading-[1.7] text-ink ${PROSE}`}
        >
          <GlassSky />
          <p className="text-[15px] tracking-[0.01em] text-graphite">Free prompt</p>
          <h1 className="mt-3 font-serif text-[40px] font-normal leading-[1.1] tracking-[-0.02em] sm:text-[52px]">
            Roblox story videos, made by Claude
          </h1>
          <p className="mt-6! text-[19px] leading-[1.6] text-graphite">
            The full prompt from the video. Paste it into Claude Code and it sets everything up, builds the characters
            and the town in Blender, writes the story, voices it and opens the finished video on your screen. All you
            need is a Claude subscription.
          </p>

          <h2 id="how">How to use it</h2>
          <ol>
            <li>
              Get <a href="https://claude.com/claude-code">Claude Code</a>. It comes with a Claude Pro or Max plan.
            </li>
            <li>
              Make an empty folder, open a terminal in it and type <code>claude</code>.
            </li>
            <li>Copy the prompt below and paste it in.</li>
            <li>
              Claude installs what&apos;s missing (it asks you once first), builds its toolkit and then asks for your
              idea. Give it one line, such as &quot;In this town, every lie makes you one inch shorter&quot;, or type{" "}
              <strong>you pick</strong> and it makes one up.
            </li>
          </ol>
          <p>
            You need a Mac with Apple Silicon or a PC with a decent graphics card, and about 15 GB free. The first run
            takes longest because Claude builds the toolkit and renders a test. After that, each new video starts from
            one line.
          </p>

          <h2 id="the-prompt">The prompt</h2>
          <PromptBox prompt={PROMPT} />

          <h2 id="tip">One tip</h2>
          <p>
            You&apos;ll be describing a lot of ideas to Claude. With talkflow you hold a key and say it instead of typing
            it, and the words appear in Claude Code. It&apos;s free, open source and runs on your own Mac.
          </p>
        </article>
      </main>
      <div className="mx-auto mt-[clamp(40px,6vw,72px)] max-w-[1280px] px-3 sm:px-4">
        <div className="glass">
          <GlassSky />
          <section className="mx-auto flex max-w-[1200px] flex-col items-center px-gutter py-[clamp(64px,9vw,120px)] text-center">
            <AppIcon className="size-[88px] drop-shadow-[0_18px_28px_rgba(31,30,34,0.28)]" />
            <h2 className="mt-10 font-serif text-[clamp(44px,6.4vw,84px)] leading-[0.95] font-normal tracking-[-0.025em]">
              Talk to Claude instead of typing.
            </h2>
            <p className="mt-6 max-w-[36ch] text-[19px] text-graphite">
              Hold a key, speak, let go. Free, open source and private by design.
            </p>
            <div className="mt-10">
              <DownloadCta />
            </div>
          </section>
        </div>
      </div>
    </>
  );
}
