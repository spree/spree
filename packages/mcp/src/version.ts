declare const __VERSION__: string

/** This package's version, written in by the build. */
export const VERSION: string = typeof __VERSION__ === 'string' ? __VERSION__ : '0.0.0'
