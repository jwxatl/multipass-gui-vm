# VNC and gui-vm-1 recovery

The VM runs TigerVNC on display `:1` (port 5901), with XFCE as the session.
Connect from macOS with Finder → Go → Connect to Server →
`vnc://<host>:5901` (Screen Sharing, no client install).

## Connect

- `gui-vm-1-1.tail4d2327.ts.net:5901` — the live tailnet name after a rebuild
- `100.64.94.78:5901` — the VM's current tailnet IP (`multipass list` shows it)
- `192.168.252.9:5901` — the vmnet address, from the Mac itself

## If it doesn't respond

1. Is the guest alive at layer 2? On the Mac: `arp -n 192.168.252.9`.
   `incomplete` means the guest is not answering ARP — that is a hung guest,
   not a VNC client or port problem. Confirm with a TCP probe on 22 and 5901.
2. Guest hung (ARP incomplete, SSH and VNC both time out, qemu idle):
   a graceful `multipass restart` needs SSH and will fail. Use:
   ```
   multipass stop --force gui-vm-1
   multipass start gui-vm-1
   ```
   This drops the running desktop session — anything unsaved in it is lost.
3. SSH works but VNC does not: `multipass exec gui-vm-1 -- systemctl status
   vncserver`, check `~/.vnc/*.log` for `dbus-launch` failures (needs
   `dbus-x11`), and confirm `~/.vnc/xstartup` launches the window manager.

## Tailnet naming gotcha

Two nodes can share the bare name. After a rebuild the live node joins as
`<name>-1` and the old name stays reserved by an offline node. MagicDNS then
returns the dead address and every connection to the bare name hangs.

- `tailscale status | grep gui-vm` — look for an `offline` entry
- `dig +short gui-vm-1.tail4d2327.ts.net` — if it returns an offline node's
  100.x address, that is the bug
- Fix: connect to `gui-vm-1-1.tail4d2327.ts.net:5901` or the IP from
  `multipass list`, and delete the stale node in the Tailscale admin console
  so the bare name resolves to the live node again.

## Verify the desktop, not just the process

A running `vncserver` is not a desktop. In the guest:

```
multipass exec gui-vm-1 -- xwininfo -root -tree
```

Expect `xfwm4`, `xfce4-panel`, `xfdesktop` and app windows. No window manager
or no application windows means the session died even though the service
reports active — check `~/.vnc/*.log` and the display socket in `/tmp/.X11-unix/`.