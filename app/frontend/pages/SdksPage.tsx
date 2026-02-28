import { Button } from "@/components/Button";
import { Heading } from "@/components/Heading";
import { Feedback } from "@/components/Feedback";
import { Prose } from "@/components/Prose";

const libraries = [
  {
    href: "#",
    name: "PHP",
    description:
      "A popular general-purpose scripting language that is especially suited to web development.",
    color: "bg-indigo-500",
    abbr: "PHP",
  },
  {
    href: "#",
    name: "Ruby",
    description:
      "A dynamic, open source programming language with a focus on simplicity and productivity.",
    color: "bg-red-500",
    abbr: "RB",
  },
  {
    href: "#",
    name: "Node.js",
    description:
      "An open-source, cross-platform JavaScript runtime environment.",
    color: "bg-green-600",
    abbr: "JS",
  },
  {
    href: "#",
    name: "Python",
    description:
      "A programming language that lets you work quickly and integrate systems more effectively.",
    color: "bg-blue-500",
    abbr: "PY",
  },
  {
    href: "#",
    name: "Go",
    description:
      "An open-source programming language supported by Google with built-in concurrency.",
    color: "bg-cyan-500",
    abbr: "GO",
  },
];

export function SdksPage() {
  return (
    <article className="flex h-full flex-col pt-16 pb-10">
      <Prose className="flex-auto">
        <h1>SDKs</h1>

        <p className="lead">
          The best way to interact with our API is to use one of our official
          libraries. Today we offer fine-tuned libraries for several of your
          favorite languages.
        </p>

        <div className="my-16 xl:max-w-none">
          <Heading level={2} id="official-libraries">
            Official libraries
          </Heading>
          <div className="not-prose mt-4 grid grid-cols-1 gap-x-6 gap-y-10 border-t border-zinc-900/5 pt-10 sm:grid-cols-2 xl:max-w-none xl:grid-cols-3 dark:border-white/5">
            {libraries.map((library) => (
              <div key={library.name} className="flex flex-row-reverse gap-6">
                <div className="flex-auto">
                  <h3 className="text-sm font-semibold text-zinc-900 dark:text-white">
                    {library.name}
                  </h3>
                  <p className="mt-1 text-sm text-zinc-600 dark:text-zinc-400">
                    {library.description}
                  </p>
                  <p className="mt-4">
                    <Button to={library.href} variant="text" arrow="right">
                      Read more
                    </Button>
                  </p>
                </div>
                <div
                  className={`h-12 w-12 flex-none rounded-lg ${library.color} flex items-center justify-center text-white text-xs font-bold`}
                >
                  {library.abbr}
                </div>
              </div>
            ))}
          </div>
        </div>
      </Prose>
      <footer className="mx-auto mt-16 w-full max-w-2xl lg:max-w-5xl">
        <Feedback />
      </footer>
    </article>
  );
}
