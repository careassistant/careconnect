const React = require('react')

module.exports = {
  ContentEditable: ({ className, 'aria-placeholder': ariaPlaceholder, placeholder }) =>
    React.createElement(
      'div',
      null,
      React.createElement('div', { className, role: 'textbox', 'aria-placeholder': ariaPlaceholder }),
      placeholder,
    ),
}
