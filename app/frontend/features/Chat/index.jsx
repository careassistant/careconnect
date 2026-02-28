import { ChatBox } from "./Box";
import { Conversation } from "./Conversation";
// import { Header } from "./Header";

export function Chat() {
  return (
    <div className="flex flex-col">
      {/* <Header /> */}
      <Conversation />
      <ChatBox />
    </div>
  )
}
