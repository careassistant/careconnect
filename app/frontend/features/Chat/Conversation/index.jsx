import { useEffect, useImperativeHandle, useLayoutEffect, useRef, useMemo, useState, useCallback, forwardRef } from "react";
import { useWindowVirtualizer } from "@tanstack/react-virtual";
import { useInfiniteQuery, useQueryClient } from "@tanstack/react-query";
import { SendingMessage } from "./SendingMessage"
import { ThinkingIndicator } from "./ThinkingIndicator"
import { Header } from "../Header"
import { fetchMessages, PAGE_SIZE } from "./fetchMessages"
import { VirtualRow } from "./VirtualRow"
import i18n from "@/i18n"
import { ChevronDownIcon } from "@heroicons/react/24/solid"

export const Conversation = forwardRef(function Conversation({ thinking, sending }, ref) {
  const listRef = useRef(null);
  const scrollMarginRef = useRef(0);
  const lastMessageIdRef = useRef(null);
  const [showScrollBottom, setShowScrollBottom] = useState(false);
  const queryClient = useQueryClient();

  const {
    data,
    fetchPreviousPage,
    hasPreviousPage,
    isFetchingPreviousPage,
    status,
  } = useInfiniteQuery({
    queryKey: ['assistant', 'messages'],
    queryFn: fetchMessages,
    initialPageParam: 0,
    getNextPageParam: () => undefined,
    getPreviousPageParam: (firstPage) => {
      if (!firstPage || firstPage.length < PAGE_SIZE) return undefined
      const oldest = firstPage[0]
      return oldest.time
    },
  })

  const messages = useMemo(
    () => data?.pages.flatMap(page => page) ?? [],
    [data]
  )

  useImperativeHandle(ref, () => ({
    addMessage(msg) {
      queryClient.setQueryData(['assistant', 'messages'], (old) => {
        if (!old) return { pages: [[msg]], pageParams: [0] }
        const pages = [...old.pages]
        pages[pages.length - 1] = [...pages[pages.length - 1], msg]
        return { ...old, pages }
      })
    },
  }))

  const loadOlder = useCallback(() => {
    if (hasPreviousPage && !isFetchingPreviousPage) fetchPreviousPage()
  }, [hasPreviousPage, isFetchingPreviousPage, fetchPreviousPage])

  useLayoutEffect(() => {
    scrollMarginRef.current = listRef.current?.offsetTop ?? 0;
  }, []);

  useEffect(() => {
    function handleScroll() {
      const scrollBottom = window.innerHeight + window.scrollY
      const docHeight = document.documentElement.scrollHeight
      setShowScrollBottom(docHeight - scrollBottom > 400)
    }
    window.addEventListener("scroll", handleScroll, { passive: true })
    return () => window.removeEventListener("scroll", handleScroll)
  }, [])

  const virtualizer = useWindowVirtualizer({
    count: messages.length,
    estimateSize: () => 80,
    overscan: 5,
    scrollMargin: scrollMarginRef.current,
  });

  useEffect(() => {
    if (messages.length === 0) return
    const lastId = messages[messages.length - 1]?.id
    const isNewMessage = lastId !== lastMessageIdRef.current
    lastMessageIdRef.current = lastId

    if (isNewMessage) {
      virtualizer.scrollToIndex(messages.length - 1, { align: "end", behavior: "smooth" })
    }
  }, [messages, thinking, sending]);

  const scrollToBottom = useCallback(() => {
    if (messages.length > 0) {
      virtualizer.scrollToIndex(messages.length - 1, { align: "end", behavior: "smooth" })
    }
  }, [messages.length, virtualizer])

  return (
    <>
      {status === 'success' && messages.length === 0 && <Header />}
      <div className="px-4 py-2 relative w-[95%] mx-auto text-center">
        {hasPreviousPage && (
          <button
            onClick={loadOlder}
            disabled={isFetchingPreviousPage}
            className="text-sm text-gray-500 hover:text-gray-700 dark:text-gray-400 dark:hover:text-gray-200"
          >
            {isFetchingPreviousPage ? i18n.t('care_connect.chat.loading') : i18n.t('care_connect.chat.load_older_messages')}
          </button>
        )}
      </div>
      <div ref={listRef}>
        <div
          className="relative w-[95%] mx-auto"
          style={{ height: `${virtualizer.getTotalSize()}px` }}
        >
          {virtualizer.getVirtualItems().map((item) => (
            <VirtualRow
              key={item.key}
              ref={virtualizer.measureElement}
              item={item}
              msg={messages[item.index]}
              scrollMargin={virtualizer.options.scrollMargin}
            />
          ))}

          {showScrollBottom && (
            <button
              onClick={scrollToBottom}
              className="fixed left-[auto] right-[auto] bottom-[180px] right-6 z-10 flex items-center gap-1.5 rounded-full bg-white/60 backdrop-blur-md px-3 py-1.5 shadow-md ring-1 ring-zinc-200/50 hover:bg-white/80 dark:bg-zinc-800/60 dark:ring-zinc-700/50 dark:hover:bg-zinc-800/80 transition-opacity"
            >
              <ChevronDownIcon className="h-4 w-4 text-zinc-500 dark:text-zinc-400" />
              <span className="text-xs font-medium text-zinc-500 dark:text-zinc-400">{i18n.t('care_connect.chat.scroll_to_bottom')}</span>
            </button>
          )}
        </div>
      </div>

      <div className="px-4 py-2 relative w-[95%] mx-auto">
        {sending && <SendingMessage text={sending} />}
        {thinking && <ThinkingIndicator />}
      </div>
    </>
  );
})
