defmodule ScenicWidgets.TextField.UpdateTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, State}

  # A host that names its field gets new props through handle_update/3
  # (State.take_update/2) instead of a fresh field. Merlinex's cards re-render
  # whenever another card is created or saved; before this, every re-render
  # reset a draft being typed to the stored text.

  test "an editing field keeps a draft the host has not seen saved" do
    field = type(field("stored", editable: true, focused: true), " draft")
    assert field.lines == ["stored draft"]

    updated = State.take_update(field, field("stored", editable: true, focused: true))

    assert updated.lines == ["stored draft"]
    assert updated.cursor == field.cursor
    assert updated.undo_stack == field.undo_stack
  end

  test "a host repeating the focus it gave leaves the field's own focus alone" do
    clicked_away = %{field("x", editable: true, focused: true) | focused: false}

    updated = State.take_update(clicked_away, field("x", editable: true, focused: true))

    refute updated.focused
  end

  test "a host changing the focus it asks for moves it" do
    field = field("x", editable: true, focused: false)

    assert State.take_update(field, field("x", editable: true, focused: true)).focused

    refute State.take_update(
             %{field | seeded_focused: true, focused: true},
             field("x", editable: true, focused: false)
           ).focused
  end

  test "a draft survives a second update, since the host still gives the old text" do
    field = type(field("stored", editable: true, focused: true), "!")
    once = State.take_update(field, field("stored", editable: true, focused: false))
    twice = State.take_update(once, field("stored", editable: true, focused: false))

    assert twice.lines == ["stored!"]
  end

  test "a field made read-only takes the host's text (cancel, or a save)" do
    field = type(field("stored", editable: true, focused: true), " draft")

    updated = State.take_update(field, field("stored", editable: false, focused: false))

    assert updated.lines == ["stored"]
    refute updated.editable
  end

  test "an untouched field takes new text from the host" do
    field = field("old", editable: true, focused: false)

    updated = State.take_update(field, field("new", editable: true, focused: false))

    assert updated.lines == ["new"]
    assert updated.seeded_lines == ["new"]
  end

  test "a one-line field given a long text shows the caret at its end, not the old scroll (Merlinex M-702)" do
    long = "tag:a-very-long-tag-name-that-goes-on-and-on-110-xxxxxxxxxxxxxxx"
    field = field("", editable: true, focused: false)
    assert field.scroll.offset_x == 0

    # As handle_update/3 does: take the props, lay out again (which clamps
    # the old scroll to the old, empty text), then follow the caret.
    updated =
      field
      |> State.take_update(field(long, editable: true, focused: false))
      |> State.recalculate_scroll_viewport()
      |> Reducer.update_scroll_content_size()
      |> then(&State.caret_into_view_on_host_text(field, &1))

    assert updated.lines == [long]
    assert updated.cursor == {1, String.length(long) + 1}
    caret_x = State.string_width(updated, long)
    assert updated.scroll.offset_x > 0
    assert caret_x - updated.scroll.offset_x <= 300, "the caret at #{caret_x} px is past the 300 px frame scrolled #{updated.scroll.offset_x}"

    # The same text again keeps the scroll it has, and so does a body.
    assert State.caret_into_view_on_host_text(updated, updated) == updated
    body = %{updated | mode: :multi_line, scroll: field.scroll}
    assert State.caret_into_view_on_host_text(field, body) == body
  end

  test "a one-line field made with a long text and its caret at the end opens showing the caret (Merlinex M-702 item 5, F-613)" do
    long = "a-very-long-tag-name-for-the-caret-route-check-on-and-on-END"
    made = field(long, editable: true, focused: false)

    caret_x = State.string_width(made, long)
    assert caret_x > 300
    assert made.scroll.offset_x > 0, "the field opened on the text's start, the caret at #{caret_x} px out of view"
    assert caret_x - made.scroll.offset_x <= 300

    # Its caret at the start, or a text that fits: the field opens unscrolled.
    at_start = %{made | cursor: {1, 1}, scroll: %{made.scroll | offset_x: 0}}
    assert State.ensure_cursor_visible(at_start).scroll.offset_x == 0
    assert field("short", editable: true, focused: false).scroll.offset_x == 0
  end

  test "a focused multi-line field made with a text taller than itself and its caret at the end opens showing the caret (Merlinex M-702 item 8, F-621)" do
    long = Enum.map_join(1..40, "\n", &"line #{&1}") <> "\nREAL END"
    made = note(long, focused: true)

    line_h = State.line_height(made)
    caret_bottom = 41 * line_h
    assert caret_bottom > 120
    assert made.scroll.offset_y > 0, "the note opened at its top, the caret's row at #{caret_bottom} px out of view"
    assert caret_bottom - made.scroll.offset_y <= 120
    assert made.vertical_scroll_offset == -made.scroll.offset_y

    # Not focused (a card body beside a focused title), or the host asks for a
    # first visible line: the field opens where it did.
    assert note(long, focused: false).scroll.offset_y == 0
    assert note(long, focused: true, first_visible_line: 1).scroll.offset_y == 0
    # A text that fits opens unscrolled.
    assert note("one\ntwo", focused: true).scroll.offset_y == 0
  end

  test "an unchanged text keeps the caret where the user left it" do
    field = %{field("same text", editable: true, focused: true) | cursor: {1, 3}}

    updated = State.take_update(field, field("same text", editable: true, focused: true))

    assert updated.cursor == {1, 3}
  end

  test "the host's frame and focus win, and the blink timer is carried for the caller" do
    field = %{field("x", editable: true, focused: true) | cursor_timer: :a_timer}
    wider = field("x", editable: true, focused: false, width: 500)

    updated = State.take_update(field, wider)

    assert updated.frame.size.width == 500
    refute updated.focused
    assert updated.cursor_timer == :a_timer
  end

  # Keys that arrive long after the focus (the reducer ignores a codepoint
  # in the first moments after focus).
  defp note(text, opts) do
    State.new(
      %{
        id: :note_field,
        frame: Widgex.Frame.new(%{pin: {0, 0}, size: {300, 120}}),
        initial_text: text,
        initial_cursor: {length(String.split(text, "\n")), String.length(List.last(String.split(text, "\n"))) + 1},
        mode: :multi_line,
        input_mode: :direct,
        editable: true,
        focused: Keyword.fetch!(opts, :focused),
        font: %{
          name: :ibm_plex_mono,
          size: 16,
          path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
        }
      }
      |> Map.merge(Map.new(Keyword.take(opts, [:first_visible_line])))
    )
  end

  defp type(state, text) do
    state = %{state | focus_time: nil}

    text
    |> String.graphemes()
    |> Enum.reduce(state, fn char, acc ->
      {:event, {:text_changed, _, _}, acc} = Reducer.process_input(acc, {:codepoint, {char, []}})
      acc
    end)
  end

  # A prompt drawn over a host's field owns the clicks inside the field's
  # frame (Merlinex's card prompts, M-61): the field hears them through
  # request_input, and must not move its caret or take focus from them.
  test "a shielded field drops a click inside its frame and leaves its caret" do
    shielded = %{field("stored", editable: true, focused: true) | click_shield: true}
    scene = %Scenic.Scene{assigns: %{state: shielded}}

    assert {:noreply, ^scene} =
             ScenicWidgets.TextField.handle_input({:cursor_button, {:btn_left, 1, [], {2, 10}}}, nil, scene)
  end

  test "the host's click shield comes and goes with its props" do
    plain = field("x", editable: true, focused: true)

    shielded = State.take_update(plain, %{field("x", editable: true, focused: true) | click_shield: true})
    assert shielded.click_shield

    refute State.take_update(shielded, field("x", editable: true, focused: true)).click_shield
  end

  # The prompt owns the keys as well (M-116): nothing typed reaches the
  # text under it, Escape included (the host answers Escape itself).
  test "a key-shielded field drops characters and keys, Escape too" do
    shielded = %{field("stored", editable: true, focused: true) | key_shield: true}
    scene = %Scenic.Scene{assigns: %{state: shielded}}

    for input <- [{:codepoint, {"Z", []}}, {:key, {:key_z, 1, []}}, {:key, {:key_backspace, 1, []}}, {:key, {:key_enter, 1, []}}, {:key, {:key_esc, 1, []}}] do
      assert {:noreply, ^scene} = ScenicWidgets.TextField.handle_input(input, nil, scene)
    end
  end

  test "the host's key shield comes and goes with its props" do
    plain = field("x", editable: true, focused: true)

    shielded = State.take_update(plain, %{field("x", editable: true, focused: true) | key_shield: true})
    assert shielded.key_shield

    refute State.take_update(shielded, field("x", editable: true, focused: true)).key_shield
  end

  # Merlinex M-665 item 27 (F-633): a card titled "New TidBit" asks for its
  # title selected each time it enters editing, so the first key replaces the
  # placeholder. The field runs on across a Discard (named), so the ask came
  # only to a field already started and was lost: the caret sat after
  # "New TidBit" and the typed title was added to it.
  test "a field the host makes editable with initial_selection starts selected again" do
    viewing = field("New TidBit", editable: false, focused: false)
    assert viewing.selection == nil

    editing =
      State.take_update(
        viewing,
        field("New TidBit", editable: true, focused: true, initial_selection: :all)
      )

    assert editing.selection == {{1, 1}, {1, 11}}
    assert editing.cursor == {1, 11}
  end

  test "a field already editable keeps its own selection when the host asks for one again" do
    editing = field("New TidBit", editable: true, focused: true, initial_selection: :all)
    moved = %{editing | selection: nil, cursor: {1, 4}}

    again =
      State.take_update(
        moved,
        field("New TidBit", editable: true, focused: true, initial_selection: :all)
      )

    assert again.selection == nil
    assert again.cursor == {1, 4}
  end

  test "a field made editable without initial_selection keeps no selection" do
    viewing = field("Title", editable: false, focused: false)
    editing = State.take_update(viewing, field("Title", editable: true, focused: true))
    assert editing.selection == nil
  end

  defp field(text, opts) do
    State.new(%{
      id: :title_field,
      frame: Widgex.Frame.new(%{pin: {0, 0}, size: {Keyword.get(opts, :width, 300), 30}}),
      initial_text: text,
      initial_cursor: {1, String.length(text) + 1},
      mode: :single_line,
      input_mode: :direct,
      editable: Keyword.fetch!(opts, :editable),
      focused: Keyword.fetch!(opts, :focused),
      initial_selection: Keyword.get(opts, :initial_selection),
      font: %{
        name: :ibm_plex_mono,
        size: 16,
        path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
      }
    })
  end
end
