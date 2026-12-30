// FilePath: apps/mobile/src/app/device.ts

/** Only the iPhone runs voice models itself, and only its keyboard needs a session. */
export const IS_IPHONE = /iPhone|iPad|iPod/.test(navigator.userAgent);
