defmodule ScenicWidgets.TextField.BackspaceOnEmptyTest do
  # A tag field's host takes off the last tag chip on a Backspace in the
  # empty field (Merlinex M-548, F-451), but `{:text_changed, id, ""}` comes
  # for any edit that leaves the field empty. With `backspace_on_empty: true`
  # a plain Backspace press in an empty single-line field sends
  # `{:backspace_on_empty, id}` instead; without it nothing changes.
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField
  alias ScenicWidgets.TextField.{Reducer, State}

  @font_path Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)

  defp field(text, opts) do
    State.new(%{
      id: :tags,
      frame: Widgex.Frame.new(%{pin: {0, 0}, size: {200, 32}}),
      initial_text: text,
      mode: Keyword.get(opts, :mode, :single_line),
      input_mode: :direct,
      editable: true,
      font: %{name: :ibm_plex_mono, size: 16, path: @font_path},
      focused: true,
      backspace_on_empty: Keyword.get(opts, :backspace_on_empty, true)
    })
  end

  defp backspace(state, key_state, mods \\ []),
    do: Reducer.process_input(state, TextField.normalize_modifiers({:key, {:key_backspace, key_state, mods}}))

  test "a Backspace press in the empty field sends backspace_on_empty" do
    state = field("", [])
    assert {:event, {:backspace_on_empty, :tags}, ^state} = backspace(state, 1)
  end

  test "with Caps Lock on it still does" do
    state = field("", [])
    assert {:event, {:backspace_on_empty, :tags}, ^state} = backspace(state, 1, [:caps_lock])
  end

  test "a held Backspace's repeat in the empty field sends nothing new" do
    state = field("", [])
    assert {:event, {:text_changed, :tags, ""}, _} = backspace(state, 2)
  end

  test "a Backspace in a field with text deletes as before" do
    state = %{field("ab", []) | cursor: {1, 3}}
    assert {:event, {:text_changed, :tags, "a"}, _} = backspace(state, 1)
  end

  test "the last character's Backspace empties the field and sends text_changed" do
    state = %{field("a", []) | cursor: {1, 2}}
    assert {:event, {:text_changed, :tags, ""}, _} = backspace(state, 1)
  end

  test "off by default: an empty field sends text_changed as before" do
    state = field("", backspace_on_empty: false)
    assert {:event, {:text_changed, :tags, ""}, _} = backspace(state, 1)
  end

  test "a multi-line field never sends it" do
    state = field("", mode: :multi_line)
    assert {:event, {:text_changed, :tags, ""}, _} = backspace(state, 1)
  end
end
