// FilePath: apps/mobile/src/app/useTextScale.ts
import { useCallback, useState } from "react";
import { IS_IPHONE } from "./device";
import { useOnReturn } from "./useOnReturn";

/** Body text at the iPhone's default text size, in points. */
const DEFAULT_BODY = 17;

function readScale(): number {
    if (!IS_IPHONE) return 1;
    const probe = document.createElement("span");
    probe.style.font = "-apple-system-body";
    document.body.append(probe);
    const size = parseFloat(window.getComputedStyle(probe).fontSize);
    probe.remove();
    return size > 0 ? size / DEFAULT_BODY : 1;
}

/**
 * How much larger than the default the iPhone's text size setting is; a web view does not follow
 * it by itself. Android's scales its text without help, so there it is always 1.
 */
export function useTextScale(): number {
    const [scale, setScale] = useState(readScale);
    const readAgain = useCallback(() => {
        setScale(readScale());
    }, []);
    useOnReturn(readAgain);
    return scale;
}
