// Adapted from Catalyst v1 link.jsx (upstream TODO stub) — wraps react-router-dom's
// Link so in-app navigation stays client-side. Keep forwardRef + Headless.DataInteractive
// so Catalyst hover/active states propagate through dropdown/sidebar consumers.
// See app/frontend/components/catalyst/README.md for provenance.

import * as Headless from '@headlessui/react'
import React, { forwardRef } from 'react'
import { Link as RouterLink } from 'react-router-dom'

export const Link = forwardRef(function Link({ href, to, ...props }, ref) {
  const target = to ?? href
  const isExternal =
    typeof target === 'string' &&
    (target.startsWith('http://') ||
      target.startsWith('https://') ||
      target.startsWith('mailto:') ||
      target.startsWith('tel:'))

  return (
    <Headless.DataInteractive>
      {isExternal ? (
        <a href={target} ref={ref} {...props} />
      ) : (
        <RouterLink to={target} ref={ref} {...props} />
      )}
    </Headless.DataInteractive>
  )
})
