module.exports = {
  testEnvironment: 'jsdom',
  rootDir: '..',
  setupFilesAfterEnv: ['<rootDir>/jest/jest.setup.cjs'],
  transform: {
    '^.+\\.[jt]sx?$': 'babel-jest',
  },
  moduleNameMapper: {
    '^@/(.*)$': '<rootDir>/app/frontend/$1',
    '^lexical$': '<rootDir>/jest/__mocks__/lexical.cjs',
    '^@lexical/react/(.*)$': '<rootDir>/jest/__mocks__/lexical-react/$1.cjs',
    '^@tanstack/react-virtual$': '<rootDir>/jest/__mocks__/@tanstack/react-virtual.cjs',
    '^@rails/actioncable$': '<rootDir>/jest/__mocks__/@rails/actioncable.cjs',
    '^react-markdown$': '<rootDir>/jest/__mocks__/react-markdown.cjs',
    '^remark-gfm$': '<rootDir>/jest/__mocks__/remark-gfm.cjs',
    '^remark-breaks$': '<rootDir>/jest/__mocks__/remark-breaks.cjs',
    '^remark-github-blockquote-alert$': '<rootDir>/jest/__mocks__/remark-github-blockquote-alert.cjs',
    '^@toon-format/toon$': '<rootDir>/jest/__mocks__/@toon-format/toon.cjs',
    '\\.(css|less|scss|sass)$': 'identity-obj-proxy',
  },
  testMatch: [
    '<rootDir>/app/frontend/**/__tests__/**/*.{js,jsx,ts,tsx}',
    '<rootDir>/app/frontend/**/*.test.{js,jsx,ts,tsx}',
  ],
  transformIgnorePatterns: ['/node_modules/'],
}
