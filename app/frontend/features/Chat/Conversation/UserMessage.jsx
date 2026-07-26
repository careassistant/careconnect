import Markdown from "react-markdown";
import remarkGfm from "remark-gfm";
import remarkBreaks from "remark-breaks";
import { UserAvatar } from "./UserAvatar";
import { RelativeTime } from "../RelativeTime";

export function UserMessage({ message, avatar = false }) {
  return (
    <div>
      <div className="flex items-end justify-end gap-2">
        <div className="max-w-[70%] rounded-2xl rounded-br-sm bg-emerald-500 px-4 py-2.5 text-sm text-white shadow-sm prose prose-sm prose-invert prose-p:my-0 prose-headings:my-1 prose-ul:my-1 prose-ol:my-1">
          <Markdown remarkPlugins={[remarkGfm, remarkBreaks]}>
            {message.text}
          </Markdown>
        </div>
        {avatar && <UserAvatar />}
      </div>
      <RelativeTime
        time={message.time}
        align="right"
        className={avatar ? "pr-10" : ""}
      />
    </div>
  );
}
