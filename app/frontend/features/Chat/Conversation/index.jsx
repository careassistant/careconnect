import {
  useEffect,
  useImperativeHandle,
  useLayoutEffect,
  useRef,
  useMemo,
  useState,
  useCallback,
  forwardRef,
} from "react";
import { useWindowVirtualizer } from "@tanstack/react-virtual";
import { useInfiniteQuery, useQueryClient } from "@tanstack/react-query";
import { EphemeralMessage } from "./EphemeralMessage";
import { SendingMessage } from "./SendingMessage";
import { ThinkingIndicator } from "./ThinkingIndicator";
import { Header } from "../Header";
import { fetchMessages, PAGE_SIZE } from "./fetchMessages";
import { VirtualRow } from "./VirtualRow";
import { ScrollToBottom } from "./ScrollToBottom";
import { LoadOlderMessages } from "./LoadOlderMessages";
import { useCareApp } from "../CareAppContext";
import { useAutocompleteSuggestions } from "@/features/Chat/AutocompleteContext.jsx";

export const Conversation = forwardRef(function Conversation(_, ref) {
  const listRef = useRef(null);
  const scrollMarginRef = useRef(0);
  const lastMessageIdRef = useRef(null);
  const [showScrollBottom, setShowScrollBottom] = useState(false);
  const { thinking, sending, ephemeralMsg } = useCareApp();
  const queryClient = useQueryClient();

  const { setSuggestions } = useAutocompleteSuggestions();

  const {
    data,
    fetchPreviousPage,
    hasPreviousPage,
    isFetchingPreviousPage,
    status,
  } = useInfiniteQuery({
    queryKey: ["assistant", "messages"],
    queryFn: fetchMessages,
    initialPageParam: 0,
    getNextPageParam: () => undefined,
    getPreviousPageParam: (firstPage) => {
      if (!firstPage || firstPage.length < PAGE_SIZE) return undefined;
      const oldest = firstPage[0];
      return oldest.time;
    },
  });

  const messages = useMemo(
    () => data?.pages.flatMap((page) => page) ?? [],
    [data],
  );

  useImperativeHandle(
    ref,
    () => ({
      addMessage(msg) {
        if (msg.content?.status === "ephemeral") return;
        queryClient.setQueryData(["assistant", "messages"], (old) => {
          if (!old) return { pages: [[msg]], pageParams: [0] };
          const pages = [...old.pages];
          pages[pages.length - 1] = [...pages[pages.length - 1], msg];
          return { ...old, pages };
        });
      },
    }),
    [queryClient],
  );

  const loadOlder = useCallback(() => {
    if (hasPreviousPage && !isFetchingPreviousPage) fetchPreviousPage();
  }, [hasPreviousPage, isFetchingPreviousPage, fetchPreviousPage]);

  useLayoutEffect(() => {
    scrollMarginRef.current = listRef.current?.offsetTop ?? 0;
  }, []);

  const virtualizer = useWindowVirtualizer({
    count: messages.length,
    estimateSize: () => 80,
    overscan: 5,
    scrollMargin: scrollMarginRef.current,
  });

  useEffect(() => {
    if (messages.length === 0) return;
    const lastId = messages[messages.length - 1]?.id;
    const isNewMessage = lastId !== lastMessageIdRef.current;
    const isInitialLoad = lastMessageIdRef.current === null;
    lastMessageIdRef.current = lastId;

    if (isNewMessage) {
      virtualizer.scrollToIndex(messages.length - 1, {
        align: "end",
        behavior: isInitialLoad ? "instant" : "smooth",
      });
    }
  }, [messages, thinking, sending]);

  const scrollToBottom = useCallback(() => {
    if (messages.length > 0) {
      virtualizer.scrollToIndex(messages.length - 1, {
        align: "end",
        behavior: "smooth",
      });
    }
  }, [messages.length, virtualizer]);

  useEffect(() => {
    virtualizer.scrollToIndex(messages.length - 1, {
      align: "end",
      behavior: "instant",
    });
    function handleScroll() {
      const scrollBottom = window.innerHeight + window.scrollY;
      const docHeight = document.documentElement.scrollHeight;
      setShowScrollBottom(docHeight - scrollBottom > 400);
    }
    window.addEventListener("scroll", handleScroll, { passive: true });
    return () => window.removeEventListener("scroll", handleScroll);
  }, []);

  useEffect(() => {
    if (ephemeralMsg || sending || thinking) setSuggestions([]);

  }, [setSuggestions, ephemeralMsg, sending, thinking])

  return (
    <>
      {status === "success" && messages.length === 0 && <Header />}
      <div className="px-4 py-2 relative w-[95%] mx-auto text-center">
        {hasPreviousPage && (
          <LoadOlderMessages
            onClick={loadOlder}
            loading={isFetchingPreviousPage}
          />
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
              isLast={item.index === messages.length - 1}
              scrollMargin={virtualizer.options.scrollMargin}
            />
          ))}
        </div>

        {showScrollBottom && <ScrollToBottom onClick={scrollToBottom} />}
      </div>

      { (ephemeralMsg || sending || thinking) && (
        <div className="px-4 py-2 relative w-[95%] mx-auto">
          {sending && <SendingMessage text={sending} />}
          {thinking && !ephemeralMsg && <ThinkingIndicator />}
          {ephemeralMsg && <EphemeralMessage message={ephemeralMsg} />}
        </div>
      ) }
    </>
  );
});
