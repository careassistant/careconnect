import { UserAvatar } from "./UserAvatar";
import { MessageTime } from "./MessageTime";

export function UserMessage({ message, avatar = false }) {
  return (
    <div>
      <div className="flex items-end justify-end gap-2">
        <div className="max-w-[70%] rounded-2xl rounded-br-sm bg-emerald-500 px-4 py-2.5 text-sm text-white shadow-sm">
          {message.text}
        </div>
        {avatar && <UserAvatar />}
      </div>
      <MessageTime
        time={message.time}
        align="right"
        className={avatar ? "pr-10" : ""}
      />
    </div>
  );
}
