defmodule ScenicWidgets.LockKeys do
  @moduledoc """
  The lock keys (Caps Lock, Num Lock) as modifiers.

  scenic_driver_local lists `:caps_lock` (and, on GLFW with lock-key mods,
  `:num_lock`) in the modifiers of every key and every cursor press while the
  lock is on. A lock changes which character a key types, never what a press
  means, so a widget whose clauses match modifiers exactly (`[]` for a plain
  press) drops them at the door: with Caps Lock on, a press on a MenuBar
  header or a SideNav chevron used to match nothing (Merlinex M-561, F-462;
  TextField's keys: M-537).
  """

  @lock_keys [:caps_lock, :num_lock]

  @doc "The modifiers without the lock keys."
  def drop(mods) when is_list(mods), do: mods -- @lock_keys

  @doc """
  A cursor press or release with the lock keys dropped from its modifiers;
  any other input as it is.
  """
  def normalize_press({:cursor_button, {button, action, mods, coords}}),
    do: {:cursor_button, {button, action, drop(mods), coords}}

  def normalize_press(input), do: input
end
