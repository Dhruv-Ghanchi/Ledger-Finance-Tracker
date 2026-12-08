import * as React from "react";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import {
  Drawer,
  DrawerContent,
  DrawerDescription,
  DrawerFooter,
  DrawerHeader,
  DrawerTitle,
} from "@/components/ui/drawer";
import { cn } from "@/lib/utils";

const MobileContext = React.createContext(false);

export function useIsMobileViewport(breakpoint = 640) {
  const [isMobile, setIsMobile] = React.useState(() => {
    if (typeof window === "undefined" || typeof window.matchMedia !== "function") {
      return false;
    }
    return window.matchMedia(`(max-width: ${breakpoint - 1}px)`).matches;
  });

  React.useEffect(() => {
    if (typeof window === "undefined" || typeof window.matchMedia !== "function") {
      return undefined;
    }
    const mq = window.matchMedia(`(max-width: ${breakpoint - 1}px)`);
    const update = () => setIsMobile(mq.matches);
    update();
    if (typeof mq.addEventListener === "function") {
      mq.addEventListener("change", update);
      return () => mq.removeEventListener("change", update);
    }
    mq.addListener?.(update);
    return () => mq.removeListener?.(update);
  }, [breakpoint]);

  return isMobile;
}

export function ResponsiveDialog({ open, onOpenChange, children }) {
  const isMobile = useIsMobileViewport(640);
  const Root = isMobile ? Drawer : Dialog;
  return (
    <MobileContext.Provider value={isMobile}>
      <Root open={open} onOpenChange={onOpenChange}>
        {children}
      </Root>
    </MobileContext.Provider>
  );
}

export function ResponsiveDialogContent({ className, children, ...props }) {
  const isMobile = React.useContext(MobileContext);
  if (isMobile) {
    return (
      <DrawerContent
        className={cn(
          "max-h-[90vh] px-5 pb-6 pt-1 rounded-t-[20px] depth-e3",
          className
        )}
        {...props}
      >
        <div className="overflow-y-auto pt-3 space-y-4">{children}</div>
      </DrawerContent>
    );
  }
  return (
    <DialogContent className={className} {...props}>
      {children}
    </DialogContent>
  );
}

export function ResponsiveDialogHeader({ className, ...props }) {
  const isMobile = React.useContext(MobileContext);
  const Comp = isMobile ? DrawerHeader : DialogHeader;
  return <Comp className={cn(isMobile ? "px-0 pt-1 text-left" : "", className)} {...props} />;
}

export function ResponsiveDialogTitle({ className, ...props }) {
  const isMobile = React.useContext(MobileContext);
  const Comp = isMobile ? DrawerTitle : DialogTitle;
  return <Comp className={className} {...props} />;
}

export function ResponsiveDialogDescription({ className, ...props }) {
  const isMobile = React.useContext(MobileContext);
  const Comp = isMobile ? DrawerDescription : DialogDescription;
  return <Comp className={className} {...props} />;
}

export function ResponsiveDialogFooter({ className, ...props }) {
  const isMobile = React.useContext(MobileContext);
  const Comp = isMobile ? DrawerFooter : DialogFooter;
  return <Comp className={cn(isMobile ? "px-0 pt-2" : "", className)} {...props} />;
}
