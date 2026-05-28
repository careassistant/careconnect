import * as Headless from '@headlessui/react'
import clsx from 'clsx'
import React, { forwardRef } from 'react'
import { TouchTarget } from './button'
import { Link } from './link'

export function Avatar({ src = null, square = false, initials, alt = '', className, ...props }) {
  return (
    <span
      data-slot="avatar"
      {...props}
      className={clsx(
        className,
        // Basic layout
        'inline-grid shrink-0 align-middle [--avatar-radius:20%] *:col-start-1 *:row-start-1',
        'outline -outline-offset-1 outline-black/10 dark:outline-white/10',
        // Border radius
        square ? 'rounded-(--avatar-radius) *:rounded-(--avatar-radius)' : 'rounded-full *:rounded-full'
      )}
    >
      <svg fill="currentColor" viewBox="0 0 168 22" className="h-6 text-zinc-950 dark:text-white forced-colors:text-[CanvasText]">
        <path fillRule="evenodd" clipRule="evenodd" d="M6.99906 0.5L6.57031 0.742752L0.570312 10.7428V11.2572L6.57031 21.2572L6.99906 21.5H18.9991L19.3526 20.6464L16.8526 18.1464L16.4991 18H9.27424L4.8409 11L9.27424 4H16.4991L16.8526 3.85355L19.3526 1.35355L18.9991 0.5H6.99906Z" />
        <path fillRule="evenodd" clipRule="evenodd" d="M9.24 6.59 L9.06 6.69 L6.54 10.89 V11.11 L9.06 15.31 L9.24 15.41 H14.28 L14.43 15.05 L11.93 12.55 L11.77 11.91 H11.51 L10.81 11 L11.51 10.09 H11.77 L11.93 9.45 L14.43 6.95 L14.28 6.59 H9.24 Z" />
      </svg>
      {/* {initials && ( */}
      {/*   <svg */}
      {/*     className="size-full fill-current p-[5%] text-[48px] font-medium uppercase select-none" */}
      {/*     viewBox="0 0 100 100" */}
      {/*     aria-hidden={alt ? undefined : 'true'} */}
      {/*   > */}
      {/*     {alt && <title>{alt}</title>} */}
      {/*     <text x="50%" y="50%" alignmentBaseline="middle" dominantBaseline="middle" textAnchor="middle" dy=".125em"> */}
      {/*       {initials} */}
      {/*     </text> */}
      {/*   </svg> */}
      {/* )} */}
      {/* {src && <img className="size-full" src={src} alt={alt} />} */}
    </span>
  )
}

export const AvatarButton = forwardRef(function AvatarButton(
  { src, square = false, initials, alt, className, ...props },

  ref
) {
  let classes = clsx(
    className,
    square ? 'rounded-[20%]' : 'rounded-full',
    'relative inline-grid focus:not-data-focus:outline-hidden data-focus:outline-2 data-focus:outline-offset-2 data-focus:outline-blue-500'
  )

  return typeof props.href === 'string' ? (
    <Link {...props} className={classes} ref={ref}>
      <TouchTarget>
        <Avatar src={src} square={square} initials={initials} alt={alt} />
      </TouchTarget>
    </Link>
  ) : (
    <Headless.Button {...props} className={classes} ref={ref}>
      <TouchTarget>
        <Avatar src={src} square={square} initials={initials} alt={alt} />
      </TouchTarget>
    </Headless.Button>
  )
})
