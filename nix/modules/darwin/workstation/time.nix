{ lib, ... }:
{
  # Laptops follow the automatic time zone (System Settings → Date & Time); the base role's
  # fixed Europe/Berlin is for always-at-home servers.
  time.timeZone = lib.mkForce null;
}
