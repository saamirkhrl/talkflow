import type { ReactNode } from "react";
import { GlassSky } from "@/components/landing/GlassSky";

// Long-form text styles, scoped to the article so the legal and guide pages
// need no typography plugin. Headings are sans; only the page title is serif.
export const PROSE = [
  "[&_h2]:mt-14 [&_h2]:text-[22px] [&_h2]:font-semibold [&_h2]:leading-[1.3] [&_h2]:tracking-[-0.01em]",
  "[&_h3]:mt-9 [&_h3]:text-[18px] [&_h3]:font-semibold [&_h3]:leading-[1.35]",
  "[&_p]:mt-4 [&_ul]:mt-4 [&_ol]:mt-4",
  "[&_ul]:list-disc [&_ol]:list-decimal [&_ul]:pl-6 [&_ol]:pl-6 [&_li]:mt-2 [&_li]:pl-1 marker:text-graphite",
  "[&_a]:underline [&_a]:decoration-ink [&_a]:decoration-1 [&_a]:underline-offset-[3px] [&_a:hover]:decoration-2",
  "[&_strong]:font-semibold",
  "[&_code]:rounded [&_code]:bg-mist [&_code]:px-1.5 [&_code]:py-0.5 [&_code]:font-mono [&_code]:text-[0.85em] [&_code]:[overflow-wrap:anywhere]",
  "[&_hr]:my-14 [&_hr]:border-line",
].join(" ");

export const CONTACT_EMAIL = "samir@talkflow.live";
export const REPO_URL = "https://github.com/saamirkhrl/talkflow";

export function EmailLink() {
  return <a href={`mailto:${CONTACT_EMAIL}`}>{CONTACT_EMAIL}</a>;
}

type LegalPageProps = {
  title: string;
  lastUpdated: string;
  children: ReactNode;
};

export function LegalPage({ title, lastUpdated, children }: LegalPageProps) {
  return (
    <>
      <main className="px-3 pt-28 pb-14 sm:px-4 sm:pt-32 sm:pb-20">
        <article className={`glass mx-auto max-w-[860px] px-[clamp(24px,6vw,80px)] py-[clamp(40px,6vw,72px)] text-[17px] leading-[1.7] text-ink ${PROSE}`}>
          <GlassSky />
          <h1 className="font-serif text-[40px] font-normal leading-[1.1] tracking-[-0.02em] sm:text-[52px]">
            {title}
          </h1>
          {/* mt-3! beats the article's [&_p]:mt-4, which is more specific. */}
          <p className="mt-3! text-[15px] text-graphite">Last updated: {lastUpdated}</p>
          {children}
        </article>
      </main>
    </>
  );
}
