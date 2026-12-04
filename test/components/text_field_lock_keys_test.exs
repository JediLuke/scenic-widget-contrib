defmodule ScenicWidgets.TextField.LockKeysTest do
  # With Caps Lock (or Num Lock) on, the driver puts `:caps_lock` (`:num_lock`)
  # in every key's modifiers, and every chord clause matches its modifiers
  # exactly: Ctrl+A, Ctrl+C, Ctrl+V, Ctrl+Z … did nothing (Merlinex M-537,
  # F-440). The field drops the lock keys where input comes in
  # (`TextField.normalize_modifiers/1`), so a chord with a lock on does what it
  # does without one.
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField
  alias ScenicWidgets.TextField.{Reducer, State}

  @chords [
    {:key_a, [:ctrl]},
    {:key_c, [:ctrl]},
    {:key_x, [:ctrl]},
    {:key_v, [:ctrl]},
    {:key_z, [:ctrl]},
    {:key_z, [:ctrl, :shift]},
    {:key_s, [:ctrl]},
    {:key_f, [:ctrl]},
    {:key_h, [:ctrl]},
    {:key_g, [:ctrl]},
    {:key_home, [:ctrl]},
    {:key_end, [:ctrl]},
    {:key_end, [:shift]},
    {:key_left, [:ctrl, :shift]},
    {:key_tab, [:shift]}
  ]

  defp door(key, mods), do: TextField.normalize_modifiers({:key, {key, 1, mods}})

  defp direct(state, key, mods), do: Reducer.process_input(state, door(key, mods))

  defp store_backed(state, key, mods), do: Reducer.input_to_buffer_action(state, door(key, mods))

  for lock <- [:caps_lock, :num_lock], {key, mods} <- @chords do
    test "#{inspect(mods)} #{key} with #{lock} on does what it does without (direct mode)" do
      state = field("one two\nthree", {1, 5}, {{1, 1}, {1, 4}})
      key = unquote(key)
      mods = unquote(mods)

      assert direct(state, key, mods ++ [unquote(lock)]) == direct(state, key, mods)
      assert direct(state, key, [unquote(lock) | mods]) == direct(state, key, mods)
    end

    test "#{inspect(mods)} #{key} with #{lock} on does what it does without (store-backed action)" do
      state = field("one two\nthree", {1, 5}, {{1, 1}, {1, 4}})
      key = unquote(key)
      mods = unquote(mods)

      assert store_backed(state, key, mods ++ [unquote(lock)]) == store_backed(state, key, mods)
    end
  end

  test "Ctrl+A with Caps Lock on selects the whole text" do
    {_, state} = direct(field("one two\nthree", {1, 1}, nil), :key_a, [:ctrl, :caps_lock])

    assert state.selection == {{1, 1}, {2, 6}}
  end

  test "Ctrl+C with Caps Lock on copies the selection" do
    assert {:event, {:clipboard_copy, :body, "one"}, _} =
             direct(field("one two", {1, 4}, {{1, 1}, {1, 4}}), :key_c, [:ctrl, :caps_lock])
  end

  test "Ctrl+V with Num Lock on pastes" do
    assert direct(field("one", {1, 4}, nil), :key_v, [:ctrl, :num_lock]) |> elem(0) ==
             direct(field("one", {1, 4}, nil), :key_v, [:ctrl]) |> elem(0)

    assert store_backed(field("one", {1, 4}, nil), :key_v, [:ctrl, :num_lock]) == {:clipboard_paste}
  end

  test "a lock key alone changes nothing else: a plain key keeps no modifier" do
    assert door(:key_left, [:caps_lock]) == {:key, {:key_left, 1, []}}
    assert door(:key_left, [:shift, :num_lock, :caps_lock]) == {:key, {:key_left, 1, [:shift]}}
  end

  test "codepoints keep their modifiers" do
    assert TextField.normalize_modifiers({:codepoint, {"A", [:caps_lock]}}) ==
             {:codepoint, {"A", [:caps_lock]}}
  end

  defp field(text, cursor, selection) do
    %{
      State.new(%{
        id: :body,
        frame: Widgex.Frame.new(%{pin: {0, 0}, size: {420, 120}}),
        input_mode: :direct,
        initial_text: text,
        focused: true,
        font: %{
          name: :ibm_plex_mono,
          size: 16,
          path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
        }
      })
      | cursor: cursor,
        selection: selection
    }
  end
end
