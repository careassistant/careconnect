module.exports = {
  testEnvironment: 'jsdom',
  setupFilesAfterEnv: ['<rootDir>/jest.setup.cjs'],
  transform: {
    '^.+\\.[jt]sx?$': 'babel-jest',
  },
  moduleNameMapper: {
    '^@/(.*)$': '<rootDir>/app/frontend/$1',
    '^lexical$': '<rootDir>/__mocks__/lexical.cjs',
    '^@lexical/react/(.*)$': '<rootDir>/__mocks__/lexical-react/$1.cjs',
    '^@tanstack/react-virtual$': '<rootDir>/__mocks__/@tanstack/react-virtual.cjs',
    '^@rails/actioncable$': '<rootDir>/__mocks__/@rails/actioncable.cjs',
    '^react-markdown$': '<rootDir>/__mocks__/react-markdown.cjs',
    '^remark-gfm$': '<rootDir>/__mocks__/remark-gfm.cjs',
    '^@toon-format/toon$': '<rootDir>/__mocks__/@toon-format/toon.cjs',
    '\\.(css|less|scss|sass)$': 'identity-obj-proxy',
  },
  testMatch: [
    '<rootDir>/app/frontend/**/__tests__/**/*.{js,jsx,ts,tsx}',
    '<rootDir>/app/frontend/**/*.test.{js,jsx,ts,tsx}',
  ],
  transformIgnorePatterns: ['/node_modules/'],
}
