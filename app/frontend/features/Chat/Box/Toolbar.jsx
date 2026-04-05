import { useEffect, useMemo, useRef, useState } from "react";
import { $getRoot, $createParagraphNode } from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { IdentificationIcon, ChartBarIcon } from "@heroicons/react/24/solid";
import { CashRegisterIcon } from "./CashRegisterIcon";
import { ClearChatIcon } from "./ClearChatIcon";
import { QueueIcon } from "./QueueIcon";
import { useCareApp, filterCustomersByBookings, filterOrdersByStatus } from "../CareAppContext"
import { CheckingOutOrdersDropup } from "./CheckingOutOrdersDropup"
import { QueuedCustomersDropup } from "./QueuedCustomersDropup"
import { ProvidersDropup } from "./ProvidersDropup"
import { create_console_log } from '@/console_log'

const console_log = create_console_log(true, 'toolbar')

function useEditorHasText() {
  const [editor] = useLexicalComposerContext();
  const [hasText, setHasText] = useState(false);

  useEffect(() => {
    return editor.registerUpdateListener(({ editorState }) => {
      editorState.read(() => {
        setHasText($getRoot().getTextContent().trim().length > 0);
      });
    });
  }, [editor]);

  return hasText;
}

function useIsNearBottom(threshold = 400) {
  const [isNearBottom, setIsNearBottom] = useState(true);

  useEffect(() => {
    function handleScroll() {
      const scrollBottom = window.innerHeight + window.scrollY;
      const docHeight = document.documentElement.scrollHeight;
      setIsNearBottom(docHeight - scrollBottom <= threshold);
    }
    handleScroll();
    window.addEventListener("scroll", handleScroll, { passive: true });
    return () => window.removeEventListener("scroll", handleScroll);
  }, [threshold]);

  return isNearBottom;
}

function BadgeButton({ badge, children, ...props }) {
  return (
    <button {...props}>
      <span className="relative inline-flex">
        {children}
        {badge > 0 && (
          <span className="absolute -top-1 -right-1 flex h-5 min-w-5 items-center justify-center rounded-full bg-red-400 px-1 text-[10px] font-bold leading-none text-white">
            {badge > 99 ? "99+" : badge}
          </span>
        )}
      </span>
    </button>
  );
}

export function Toolbar() {
  const [editor] = useLexicalComposerContext();
  const hasText = useEditorHasText();
  const isNearBottom = useIsNearBottom();
  const showClear = hasText && isNearBottom;
  const { customers, orders, providers } = useCareApp();

  const queued_in_progress_customers = useMemo(
    () => filterCustomersByBookings(customers, ['Upcoming', 'In session'], (booking, _customer) => booking),
    [customers]
  )

  const checking_out_orders = useMemo(
    () => filterOrdersByStatus(orders, 'checking_out'),
    [orders]
  )

  const [ordersOpen, setOrdersOpen] = useState(false)
  const cashRegisterRef = useRef(null)
  const [queueOpen, setQueueOpen] = useState(false)
  const queueRef = useRef(null)
  const [providersOpen, setProvidersOpen] = useState(false)
  const providersRef = useRef(null)

  console_log({
    customers,
    orders,
    checking_out_orders,
    queued_in_progress_customers: queued_in_progress_customers.toJS(),
    providers
  })

  useEffect(() => {
    if (!ordersOpen) return
    function handleOutsideClick(e) {
      if (cashRegisterRef.current && !cashRegisterRef.current.contains(e.target)) {
        setOrdersOpen(false)
      }
    }
    document.addEventListener("mousedown", handleOutsideClick)
    return () => document.removeEventListener("mousedown", handleOutsideClick)
  }, [ordersOpen])

  useEffect(() => {
    if (!queueOpen) return
    function handleOutsideClick(e) {
      if (queueRef.current && !queueRef.current.contains(e.target)) {
        setQueueOpen(false)
      }
    }
    document.addEventListener("mousedown", handleOutsideClick)
    return () => document.removeEventListener("mousedown", handleOutsideClick)
  }, [queueOpen])

  useEffect(() => {
    if (!providersOpen) return
    function handleOutsideClick(e) {
      if (providersRef.current && !providersRef.current.contains(e.target)) {
        setProvidersOpen(false)
      }
    }
    document.addEventListener("mousedown", handleOutsideClick)
    return () => document.removeEventListener("mousedown", handleOutsideClick)
  }, [providersOpen])

  function handleClear(e) {
    e.preventDefault();
    e.stopPropagation();

    editor.update(() => {
      $getRoot().clear();
      $getRoot().append($createParagraphNode());
    });

    editor.focus();
  }

  return (
    <div className="absolute bottom-full left-0 right-0 mb-2 flex items-center gap-4 rounded-2xl bg-white/20 dark:bg-zinc-800/20 backdrop-blur-xl px-2 py-2 border border-white/15 dark:border-zinc-600/20">
      <div ref={queueRef} className="relative">
        <BadgeButton
          type="button"
          title="Customer queue"
          badge={queued_in_progress_customers.size}
          className="flex size-16 items-center justify-center rounded-xl text-teal-500 dark:text-teal-400 hover:bg-white/30 dark:hover:bg-zinc-700/40 transition"
          onMouseDown={(e) => e.preventDefault()}
          onClick={() => queued_in_progress_customers.size >= 1 && setQueueOpen(o => !o)}
        >
          <QueueIcon className="size-12" />
        </BadgeButton>
        {queueOpen && queued_in_progress_customers.size >= 1 && (
          <QueuedCustomersDropup bookings={queued_in_progress_customers} />
        )}
      </div>
      <div className="w-px h-6 bg-zinc-400/30 dark:bg-zinc-500/30" />
      <div ref={cashRegisterRef} className="relative">
        <BadgeButton
          type="button"
          title="Cash register"
          badge={checking_out_orders.size}
          className="flex size-16 items-center justify-center rounded-xl text-teal-500 dark:text-teal-400 hover:bg-white/30 dark:hover:bg-zinc-700/40 transition"
          onMouseDown={(e) => e.preventDefault()}
          onClick={() => checking_out_orders.size >= 1 && setOrdersOpen(o => !o)}
        >
          <CashRegisterIcon className="size-12" />
        </BadgeButton>
        {ordersOpen && checking_out_orders.size >= 1 && (
          <CheckingOutOrdersDropup
            orders={checking_out_orders}
            onCheckout={(ids) => {
              console_log("checkout", ids)
              setOrdersOpen(false)
            }}
          />
        )}
      </div>
      <div className="w-px h-6 bg-zinc-400/30 dark:bg-zinc-500/30" />
      <div ref={providersRef} className="relative">
        <BadgeButton
          type="button"
          title="Service professional"
          badge={providers.size}
          className="flex size-16 items-center justify-center rounded-xl text-teal-500 dark:text-teal-400 hover:bg-white/30 dark:hover:bg-zinc-700/40 transition"
          onMouseDown={(e) => e.preventDefault()}
          onClick={() => providers.size >= 1 && setProvidersOpen(o => !o)}
        >
          <IdentificationIcon className="size-12" />
        </BadgeButton>
        {providersOpen && providers.size >= 1 && (
          <ProvidersDropup providers={providers} />
        )}
      </div>
      <div className="w-px h-6 bg-zinc-400/30 dark:bg-zinc-500/30" />
      <button
        type="button"
        title="Analytics"
        className="flex size-16 items-center justify-center rounded-xl text-teal-500 dark:text-teal-400 hover:bg-white/30 dark:hover:bg-zinc-700/40 transition"
        onMouseDown={(e) => e.preventDefault()}
      >
        <ChartBarIcon className="size-12" />
      </button>
      {showClear && (
        <>
          <div className="ml-auto w-px h-6 bg-zinc-400/30 dark:bg-zinc-500/30" />
          <button
            type="button"
            title="Clear input"
            className="flex size-16 items-center justify-center rounded-xl text-zinc-400 dark:text-zinc-500 hover:text-red-400 dark:hover:text-red-400 hover:bg-white/30 dark:hover:bg-zinc-700/40 transition"
            onMouseDown={handleClear}
          >
            <ClearChatIcon className="size-10" />
          </button>
        </>
      )}
    </div>
  );
}
