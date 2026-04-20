export function create_console_log(flag, prefix) {
  return function (...args) {
    if (flag) console.log(prefix, ...args);
  };
}
