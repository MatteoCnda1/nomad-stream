import { useEffect, useState } from "react";
import { fetchRequestsEnabled } from "../api";

// Page « Demander » proposée seulement si le serveur a Seerr (SEERR_URL et SEERR_API_KEY)
export function useRequestsEnabled(): boolean {
  const [enabled, setEnabled] = useState(false);
  useEffect(() => {
    let cancelled = false;
    fetchRequestsEnabled().then((v) => !cancelled && setEnabled(v));
    return () => {
      cancelled = true;
    };
  }, []);
  return enabled;
}
