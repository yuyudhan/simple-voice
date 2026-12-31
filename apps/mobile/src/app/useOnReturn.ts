// FilePath: apps/mobile/src/app/useOnReturn.ts
import { useEffect } from "react";

/** Runs `onReturn` whenever the app comes back to the screen; keep it stable. */
export function useOnReturn(onReturn: () => void) {
    useEffect(() => {
        const onVisible = () => {
            if (document.visibilityState === "visible") onReturn();
        };
        document.addEventListener("visibilitychange", onVisible);
        return () => {
            document.removeEventListener("visibilitychange", onVisible);
        };
    }, [onReturn]);
}
