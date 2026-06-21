require('@testing-library/jest-dom')

const { TextEncoder, TextDecoder } = require('util')
global.TextEncoder = TextEncoder
global.TextDecoder = TextDecoder

// jsdom does not implement PointerEvent. @use-gesture/react checks
// `'onpointerdown' in window` to pick between pointer/touch/mouse devices.
// Without the polyfill it falls back to touch events and registers native
// window listeners instead of React synthetic props, making fireEvent-based
// gesture tests impossible. The polyfill extends MouseEvent so that clientX,
// clientY, and other mouse properties are set correctly via the init dict.
if (typeof window.PointerEvent === 'undefined') {
  class PointerEvent extends window.MouseEvent {
    constructor(type, params = {}) {
      super(type, params)
      this.pointerId = params.pointerId ?? 0
      this.pointerType = params.pointerType ?? 'mouse'
      this.isPrimary = params.isPrimary !== false
      this.width = params.width ?? 1
      this.height = params.height ?? 1
      this.pressure = params.pressure ?? 0
      this.tangentialPressure = params.tangentialPressure ?? 0
      this.tiltX = params.tiltX ?? 0
      this.tiltY = params.tiltY ?? 0
      this.twist = params.twist ?? 0
    }
  }
  window.PointerEvent = PointerEvent

  // Stub pointer capture APIs on HTMLElement so @use-gesture/react does not throw.
  const proto = window.HTMLElement.prototype
  if (typeof proto.setPointerCapture !== 'function') {
    proto.setPointerCapture = function () {}
    proto.releasePointerCapture = function () {}
    proto.hasPointerCapture = function () { return false }
  }

  // Signal pointer event support so @use-gesture/react picks the pointer device.
  window.onpointerdown = null
}

// jsdom does not implement window.matchMedia — provide a no-op stub so any
// component using useTouchDevice (or other matchMedia calls) doesn't crash.
Object.defineProperty(window, 'matchMedia', {
  writable: true,
  value: jest.fn((query) => ({
    matches: false,
    media: query,
    onchange: null,
    addEventListener: jest.fn(),
    removeEventListener: jest.fn(),
    dispatchEvent: jest.fn(),
  })),
})
