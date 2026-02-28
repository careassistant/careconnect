import { Guides } from "@/components/Guides";
import { Resources } from "@/components/Resources";
import { HeroPattern } from "@/components/HeroPattern";
import { Chat } from "@/features/Chat";

export function HomePage() {
  return (
    <>
      <HeroPattern />

      <article className="flex h-full flex-col pt-16 pb-10">
        <div className="prose dark:prose-invert flex-auto">
          <div className="[html_:where(&>*)]:mx-auto [html_:where(&>*)]:max-w-2xl lg:[html_:where(&>*)]:mx-[calc(50%-min(50%,var(--container-lg)))] lg:[html_:where(&>*)]:max-w-3xl">
            <Chat />
          </div>
        </div>

        <Guides />
        <Resources />
      </article>
    </>
  );
}
