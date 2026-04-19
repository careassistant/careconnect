import * as Headless from '@headlessui/react'
import clsx from 'clsx'
import React from 'react'

export const Popover = Headless.Popover

export const PopoverButton = Headless.PopoverButton

export function PopoverPanel({ className, anchor = 'top start', ...props }) {
  return (
    <Headless.PopoverPanel
      transition
      anchor={anchor}
      className={clsx(
        className,
        // base: floating card
        'isolate min-w-64 rounded-xl p-1 outline outline-transparent focus:outline-hidden',
        // background
        'bg-white/95 backdrop-blur-xl',
        'dark:bg-zinc-800/95',
        // ring + shadow
        'shadow-lg ring-1 ring-zinc-950/10',
        'dark:ring-white/10',
        // transitions
        'transition data-closed:opacity-0 data-closed:scale-95 data-enter:duration-150 data-enter:ease-out data-leave:duration-100 data-leave:ease-in',
      )}
      {...props}
    />
  )
}
