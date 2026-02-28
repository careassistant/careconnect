import { ChatBox } from "./Box";
import { Conversation } from "./Conversation";

export function Chat() {
  return (
    <div className="flex h-screen flex-col">
      {/* Header */}
      {/* <div className="hidden flex items-center gap-3 border-b border-zinc-200 px-4 py-3 shadow-xs bg-white dark:border-zinc-800 dark:bg-zinc-900"> */}
      {/*   <AIAvatar /> */}
      {/*   <div> */}
      {/*     <p className="text-sm font-semibold text-zinc-900 dark:text-white"> */}
      {/*       Care Connect Assistant */}
      {/*     </p> */}
      {/*     <p className="text-xs text-emerald-500">Online</p> */}
      {/*   </div> */}
      {/* </div> */}
      <Conversation />
      <ChatBox />
    </div>
  )
}
