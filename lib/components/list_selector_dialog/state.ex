defmodule ScenicWidgets.ListSelectorDialog.State do
  @moduledoc """
  State management for ListSelectorDialog component.

  The state holds all configuration and runtime data for the dialog,
  including items to display, selection state, scroll position, and theming.
  """

  alias Widgex.Frame

  @default_theme %{
    backdrop: {0, 0, 0, 180},
    dialog_bg: {50, 50, 55},
    dialog_border: {80, 80, 85},
    title: :white,
    subtitle: {150, 150, 150},
    list_bg: {40, 40, 45},
    item_bg: {60, 60, 65},
    item_hover: {70, 80, 90},
    item_selected: {70, 130, 180},
    item_text: :white,
    item_description: {150, 150, 150},
    # The selected row's description, light enough to read on item_selected
    item_description_selected: {225, 232, 240},
    button_confirm: {70, 130, 180},
    button_confirm_disabled: {60, 60, 65},
    button_cancel: {100, 100, 100},
    button_text: :white,
    scrollbar_track: {60, 60, 65},
    scrollbar_thumb: {100, 100, 110}
  }

  @default_dimensions %{
    dialog_width: 450,
    dialog_height: 370,
    list_height: 220,
    item_height: 52,
    list_padding: 10,
    button_width: 80,
    button_height: 32,
    scrollbar_width: 6
  }

  defstruct [
    :id,
    :frame,
    :title,
    :subtitle,
    :empty_label,
    :items,
    :item_key,
    :item_description_key,
    :confirm_label,
    :cancel_label,
    :theme,
    :dimensions,
    :dialog_x,
    :dialog_y,
    :selected_index,
    :hover_index,
    :scroll_offset,
    :last_click_index,
    :last_click_time,
    :double_click_ms,
    :checkable,
    :checked_key,
    # Key naming an item for good (e.g. `:uuid`): `put_items/2` keeps the
    # highlight on that item, wherever the new list puts it
    :item_id_key,
    # Where a row's name too wide for its row is cut: `:end` or `:middle`
    :cut,
    :opened_at,
    # Outside presses are ignored for `ignore_outside_press_ms` from here: the
    # opening, then each press ignored as a tail (a run of presses is one gesture)
    :outside_press_from,
    :ignore_outside_press_ms,
    :read_only,
    # {press_y, scroll_offset at the press} while the scrollbar thumb is held
    :thumb_drag
  ]

  @doc """
  Creates a new state struct with the given options.

  ## Required Options
  - `:frame` - Widgex.Frame defining the viewport size

  ## Optional Options
  - `:id` - Component identifier (default: `:list_selector_dialog`)
  - `:title` - Dialog title (default: "Select Item")
  - `:subtitle` - Subtitle text (default: "Choose an item from the list:")
  - `:items` - List of items to display (default: [])
  - `:empty_label` - Line drawn inside the list box while there are no items
    (default: nil, nothing drawn)
  - `:item_key` - Key to use for item display name (default: `:name`)
  - `:item_description_key` - Key for item description (default: `:description`)
  - `:confirm_label` - Confirm button label (default: "OK")
  - `:cancel_label` - Cancel button label (default: "Cancel"); `false` draws
    no Cancel button (Escape and a press outside still cancel)
  - `:theme` - Map of theme colors (merged with defaults)
  - `:dimensions` - Map of dimension overrides (merged with defaults)
  - `:double_click_ms` - Double-click detection threshold in ms (default: 400)
  - `:checkable` - Draw a tick box per row; a click, Enter or Space ticks or unticks
    the row instead of confirming it (default: false)
  - `:checked_key` - Key holding an item's ticked flag (default: `:checked`)
  - `:item_id_key` - Key that names an item for good, such as `:uuid`. When
    the host puts new items (`put_items/2`), the highlight stays on the item
    with the same id wherever it now sorts, and the list scrolls with it, so
    a row added or removed above it never moves the highlight onto another
    item (Merlinex F-497). Default nil: the highlight keeps its index.
  - `:ignore_outside_press_ms` - A press outside the dialog within this many
    ms of its opening is ignored instead of cancelling it (default: 0, every
    outside press cancels). A host that opens the dialog on a button press
    sets it so the second press of a double-click on that button, which
    lands on the backdrop, does not close what the first opened.
  - `:cut` - Where a row's name too wide for its row is cut: `:end` (the
    default) or `:middle`, which keeps both ends so names that start alike
    stay apart (Merlinex M-702 item 4). A description is always cut at its end.
  - `:read_only` - A table to read, not a picker (default: false): no row is
    chosen or lit, the keys scroll the list, and the confirm button works
    from the start (Merlinex M-477).
  """
  def new(opts) do
    frame = opts[:frame] || raise ArgumentError, "frame is required"
    {vp_width, vp_height} = get_size(frame)

    theme = Map.merge(@default_theme, opts[:theme] || %{})
    dimensions = Map.merge(@default_dimensions, opts[:dimensions] || %{})

    dialog_x = (vp_width - dimensions.dialog_width) / 2
    dialog_y = (vp_height - dimensions.dialog_height) / 2
    opened_at = System.monotonic_time(:millisecond)

    %__MODULE__{
      id: opts[:id] || :list_selector_dialog,
      frame: frame,
      title: opts[:title] || "Select Item",
      subtitle: opts[:subtitle] || "Choose an item from the list:",
      empty_label: opts[:empty_label],
      items: opts[:items] || [],
      item_key: opts[:item_key] || :name,
      item_description_key: opts[:item_description_key] || :description,
      confirm_label: opts[:confirm_label] || "OK",
      # `false`: no Cancel button, for a dialog whose changes apply at once
      # and so has nothing to cancel (Merlinex M-653)
      cancel_label: if(is_nil(opts[:cancel_label]), do: "Cancel", else: opts[:cancel_label]),
      theme: theme,
      dimensions: dimensions,
      dialog_x: dialog_x,
      dialog_y: dialog_y,
      selected_index: nil,
      hover_index: nil,
      scroll_offset: 0,
      last_click_index: nil,
      last_click_time: 0,
      double_click_ms: opts[:double_click_ms] || 400,
      checkable: opts[:checkable] == true,
      checked_key: opts[:checked_key] || :checked,
      item_id_key: opts[:item_id_key],
      cut: cut_option(opts[:cut]),
      opened_at: opened_at,
      outside_press_from: opened_at,
      ignore_outside_press_ms: opts[:ignore_outside_press_ms] || 0,
      read_only: opts[:read_only] == true
    }
  end

  defp cut_option(nil), do: :end
  defp cut_option(cut) when cut in [:end, :middle], do: cut

  @doc """
  Whether a checkable item is ticked.
  """
  def checked?(%__MODULE__{checked_key: key}, item) when is_map(item) do
    Map.fetch!(item, key) == true
  end

  @doc """
  Ticks or unticks the item at `index` and selects it.
  Returns `{item_as_it_now_is, state}`.
  """
  def toggle(%__MODULE__{items: items, checked_key: key} = state, index) when is_integer(index) do
    item = Enum.at(items, index)
    toggled = Map.put(item, key, not checked?(state, item))
    state = %{state | items: List.replace_at(items, index, toggled)}
    {toggled, set_selected(state, index)}
  end

  @doc """
  Takes a new list of items from the host (e.g. ticks re-read from storage),
  keeping the selection (clamped to the new list) and the scroll offset.

  With an `:item_id_key`, the selection follows its item: when the new list
  holds an item with the selected one's id at another index, that index is
  selected and the list scrolls by as many rows, so the row stays where it
  was drawn (the hover is dropped: the next pointer move finds it again).
  When the selected item is no longer in the list, nothing is selected (and
  the hover is dropped), so Enter or Space acts on nothing until the user
  picks a row again: a neighbour lit in its place would be a row the user
  never chose (Merlinex F-503).
  """
  def put_items(%__MODULE__{selected_index: nil} = state, items) when is_list(items) do
    %{state | items: items}
  end

  def put_items(%__MODULE__{item_id_key: nil, selected_index: idx} = state, items) when is_list(items) do
    set_selected(%{state | items: items}, idx)
  end

  def put_items(%__MODULE__{item_id_key: key, selected_index: idx, items: old_items} = state, items)
      when is_list(items) do
    id = Map.fetch!(Enum.at(old_items, idx), key)

    case Enum.find_index(items, &(Map.fetch!(&1, key) == id)) do
      nil ->
        %{state | items: items, selected_index: nil, hover_index: nil}

      ^idx ->
        %{state | items: items}

      new_idx ->
        %{state | items: items, selected_index: new_idx, hover_index: nil}
        |> scroll((new_idx - idx) * state.dimensions.item_height)
        |> scroll_to_selected()
    end
  end

  @doc """
  The host's new frame (its window was resized): centres the dialog in it,
  keeping the selection and the scroll (Merlinex M-579).
  """
  def put_frame(%__MODULE__{dimensions: dims} = state, frame) do
    {vp_width, vp_height} = get_size(frame)

    %{
      state
      | frame: frame,
        dialog_x: (vp_width - dims.dialog_width) / 2,
        dialog_y: (vp_height - dims.dialog_height) / 2
    }
  end

  @doc """
  Gets the currently selected item, or nil if nothing selected.
  """
  def selected_item(%__MODULE__{selected_index: nil}), do: nil
  def selected_item(%__MODULE__{selected_index: idx, items: items}) do
    Enum.at(items, idx)
  end

  @doc """
  Sets the selected index, clamping to valid range.
  """
  def set_selected(%__MODULE__{items: items} = state, index) when is_integer(index) do
    max_idx = length(items) - 1
    clamped = max(0, min(index, max_idx))
    %{state | selected_index: if(max_idx >= 0, do: clamped, else: nil)}
  end

  @doc """
  Moves selection up by one, scrolling the list so the selected row is drawn.
  """
  def select_previous(%__MODULE__{selected_index: nil} = state) do
    state |> set_selected(0) |> scroll_to_selected()
  end
  def select_previous(%__MODULE__{selected_index: idx} = state) do
    state |> set_selected(idx - 1) |> scroll_to_selected()
  end

  @doc """
  Moves selection down by one, scrolling the list so the selected row is drawn.
  """
  def select_next(%__MODULE__{selected_index: nil} = state) do
    state |> set_selected(0) |> scroll_to_selected()
  end
  def select_next(%__MODULE__{selected_index: idx} = state) do
    state |> set_selected(idx + 1) |> scroll_to_selected()
  end

  @doc """
  Selects the first row (Home), scrolling to it.
  """
  def select_first(%__MODULE__{} = state) do
    state |> set_selected(0) |> scroll_to_selected()
  end

  @doc """
  Selects the last row (End), scrolling to it.
  """
  def select_last(%__MODULE__{items: items} = state) do
    state |> set_selected(length(items) - 1) |> scroll_to_selected()
  end

  @doc """
  How many rows a page key moves: the rows one list height draws whole, at
  least one.
  """
  def page_rows(%__MODULE__{dimensions: dims}) do
    max(1, div(dims.list_height - 2 * dims.list_padding, dims.item_height))
  end

  @doc """
  Moves the selection one page down (PageDown), as SideNav's page keys do
  (Merlinex M-242, F-178). With nothing selected it counts from the first row.
  """
  def select_page_down(%__MODULE__{selected_index: nil} = state) do
    select_page_down(%{state | selected_index: 0})
  end

  def select_page_down(%__MODULE__{selected_index: idx} = state) do
    state |> set_selected(idx + page_rows(state)) |> scroll_to_selected()
  end

  @doc """
  Moves the selection one page up (PageUp), stopping at the first row. With
  nothing selected it selects the first row.
  """
  def select_page_up(%__MODULE__{selected_index: nil} = state), do: select_first(state)

  def select_page_up(%__MODULE__{selected_index: idx} = state) do
    state |> set_selected(idx - page_rows(state)) |> scroll_to_selected()
  end

  @doc """
  Scrolls the list the least it takes to draw the selected row whole, so the
  keys never move the selection onto a row the user cannot see (Merlinex
  M-119, F-079). When the list moves, the hover is dropped: the row under a
  still pointer is no longer the one lit (the next move finds it again).
  """
  def scroll_to_selected(%__MODULE__{selected_index: nil} = state), do: state

  def scroll_to_selected(%__MODULE__{dimensions: dims, selected_index: idx} = state) do
    top = dims.list_padding + idx * dims.item_height
    bottom = top + dims.item_height

    delta =
      cond do
        top - dims.list_padding < state.scroll_offset ->
          top - dims.list_padding - state.scroll_offset

        bottom + dims.list_padding > state.scroll_offset + dims.list_height ->
          bottom + dims.list_padding - dims.list_height - state.scroll_offset

        true ->
          0
      end

    case scroll(state, delta) do
      %{scroll_offset: offset} = scrolled when offset != state.scroll_offset ->
        set_hover(scrolled, nil)

      unmoved ->
        unmoved
    end
  end

  @doc """
  Sets the hover index.
  """
  def set_hover(%__MODULE__{} = state, index) do
    %{state | hover_index: index}
  end

  @doc """
  Records a click for double-click detection.
  Returns {is_double_click, updated_state}
  """
  def record_click(%__MODULE__{} = state, index) do
    now = System.monotonic_time(:millisecond)
    is_double = index == state.last_click_index and
                (now - state.last_click_time) < state.double_click_ms

    new_state = %{state |
      selected_index: index,
      last_click_index: index,
      last_click_time: now
    }

    {is_double, new_state}
  end

  @doc """
  True when a press outside the dialog at `now` (monotonic ms) comes within
  `:ignore_outside_press_ms` of the dialog opening, or of the last press so
  ignored, so it must not cancel it: the tail of the run of presses that
  opened the dialog.
  """
  def outside_press_ignored?(%__MODULE__{outside_press_from: from, ignore_outside_press_ms: ms}, now)
      when is_integer(now) do
    now - from < ms
  end

  @doc """
  Record an outside press ignored at `now` as a tail: the window starts again
  from it, so every press of a run, each within the window of the one before,
  is the gesture that opened the dialog (a slow triple-click, Merlinex M-517).
  """
  def ignore_outside_press(%__MODULE__{} = state, now) when is_integer(now) do
    %{state | outside_press_from: now}
  end

  @doc """
  Whether the confirm button acts (and is drawn live): always for a
  checkable or read-only list, else only with a row chosen.
  """
  def confirm_enabled?(%__MODULE__{checkable: true}), do: true
  def confirm_enabled?(%__MODULE__{read_only: true}), do: true
  def confirm_enabled?(%__MODULE__{selected_index: idx}), do: idx != nil

  @doc """
  A key in a read-only list scrolls it and chooses nothing (Merlinex M-477):
  Up/Down a row, PageUp/PageDown a page, Home/End to either end. Any other
  key leaves the state as it is.
  """
  def read_only_key(%__MODULE__{read_only: true, dimensions: dims, items: items} = state, key) do
    page = page_rows(state) * dims.item_height
    all = dims.list_padding * 2 + length(items) * dims.item_height

    case key do
      :key_up -> scroll(state, -dims.item_height)
      :key_down -> scroll(state, dims.item_height)
      :key_pageup -> scroll(state, -page)
      :key_pagedown -> scroll(state, page)
      :key_home -> scroll(state, -all)
      :key_end -> scroll(state, all)
      _ -> state
    end
  end

  @doc """
  Updates scroll offset, clamping to valid range.
  """
  def scroll(%__MODULE__{dimensions: dims, items: items} = state, delta) do
    total_content = dims.list_padding * 2 + length(items) * dims.item_height
    max_scroll = max(0, total_content - dims.list_height)
    new_offset = state.scroll_offset + delta
    new_offset = max(0, min(new_offset, max_scroll))
    %{state | scroll_offset: new_offset}
  end

  @doc """
  A wheel turn of `dy` notches with the pointer at window position `pos`:
  the list scrolls only when the pointer is over it, so a wheel over the
  window behind the dialog (or the dialog's title and buttons) leaves the
  list where it is, as the river and the sidebar each scroll only under the
  pointer (Merlinex F-271). After a scroll the hover is the row now under
  the pointer, the one a press would take (Merlinex F-279).
  """
  def wheel(%__MODULE__{} = state, pos, dy) do
    if in_list?(state, pos) do
      scrolled = scroll(state, -dy * 20)
      # The content moved under a still pointer: the lit row is the one under
      # it now, the one a press would take (Merlinex F-279).
      set_hover(scrolled, hover_at(scrolled, pos))
    else
      state
    end
  end

  @doc """
  The index of the row under window position `pos`, or nil when the pointer
  is off the rows (outside the list, on its scrollbar, or past the last row).
  """
  def hover_at(%__MODULE__{read_only: true}, _pos), do: nil

  def hover_at(%__MODULE__{items: items} = state, {_x, y} = pos) do
    if in_rows?(state, pos) do
      idx = index_at_position(state, y - state.dialog_y)
      if idx >= 0 and idx < length(items), do: idx, else: nil
    else
      nil
    end
  end

  @doc """
  Whether window position `{x, y}` is over the list's drawn rect.
  """
  def in_list?(%__MODULE__{dimensions: dims} = state, {x, y}) do
    local_x = x - state.dialog_x
    local_y = y - state.dialog_y
    local_x >= 20 and local_x < dims.dialog_width - 20 and in_list_area?(state, local_y)
  end

  @doc """
  Whether window position `{x, y}` is over the list's rows: the list's drawn
  rect less the scrollbar column, which takes its own presses
  (`on_scrollbar?/3`). Rows are drawn short of it, so a press on the
  scrollbar never ticks the row level with it (Merlinex M-361).
  """
  def in_rows?(%__MODULE__{} = state, {x, y} = pos) do
    in_list?(state, pos) and not on_scrollbar?(state, x - state.dialog_x, y - state.dialog_y)
  end

  @doc """
  The scrollbar's geometry in dialog-local coordinates, or nil when the
  items fit and none is drawn.
  """
  def scrollbar(%__MODULE__{items: items, dimensions: dims, scroll_offset: scroll_offset}) do
    total = dims.list_padding * 2 + length(items) * dims.item_height

    if total > dims.list_height do
      track_y = 75 + 5
      track_h = dims.list_height - 10
      thumb_h = max(20, track_h * (dims.list_height / total))
      max_scroll = total - dims.list_height

      %{
        x: dims.dialog_width - 40 - dims.scrollbar_width + 15,
        width: dims.scrollbar_width,
        track_y: track_y,
        track_h: track_h,
        thumb_y: track_y + (track_h - thumb_h) * (scroll_offset / max_scroll),
        thumb_h: thumb_h,
        max_scroll: max_scroll
      }
    end
  end

  @doc """
  Whether a dialog-local point is on the scrollbar's column: right of the
  rows' drawn edge, inside the list's rect, with a scrollbar drawn.
  """
  def on_scrollbar?(%__MODULE__{dimensions: dims} = state, local_x, local_y) do
    rows_right = 20 + dims.list_padding + item_width(dims)

    scrollbar(state) != nil and local_x >= rows_right and local_x < dims.dialog_width - 20 and
      in_list_area?(state, local_y)
  end

  @doc """
  The width of a drawn row (the renderer's, so the hit-test matches it).
  """
  def item_width(dims), do: dims.dialog_width - 40 - 2 * dims.list_padding - dims.scrollbar_width - 5

  @doc """
  A press on the scrollbar column at dialog-local `local_y`: on the thumb it
  takes hold of it (`drag_thumb/2` moves it); on the track above or below it
  pages the list one list height that way, as SideNav's track does.
  """
  def press_scrollbar(%__MODULE__{dimensions: dims} = state, local_y) do
    bar = scrollbar(state)

    cond do
      local_y < bar.thumb_y -> scroll(state, -dims.list_height)
      local_y >= bar.thumb_y + bar.thumb_h -> scroll(state, dims.list_height)
      true -> %{state | thumb_drag: {local_y, state.scroll_offset}}
    end
  end

  @doc """
  Moves the held thumb to follow the pointer at dialog-local `local_y`: the
  list scrolls by the same share of its overflow as the thumb has moved of
  its free track. A no-op with no thumb held.
  """
  def drag_thumb(%__MODULE__{thumb_drag: nil} = state, _local_y), do: state

  def drag_thumb(%__MODULE__{thumb_drag: {press_y, start_offset}} = state, local_y) do
    bar = scrollbar(state)
    free = bar.track_h - bar.thumb_h
    offset = start_offset + round((local_y - press_y) * bar.max_scroll / free)
    scroll(state, offset - state.scroll_offset)
  end

  @doc """
  Lets go of the thumb.
  """
  def release_thumb(%__MODULE__{} = state), do: %{state | thumb_drag: nil}

  @doc """
  Checks if a point is within the list area (in dialog-local coordinates).
  """
  def in_list_area?(%__MODULE__{dimensions: dims}, local_y) do
    list_top = 75
    list_bottom = list_top + dims.list_height
    local_y >= list_top and local_y < list_bottom
  end

  @doc """
  Gets the item index at a given y position (in dialog-local coordinates).
  """
  def index_at_position(%__MODULE__{dimensions: dims} = state, local_y) do
    list_y = local_y - 75 - dims.list_padding + state.scroll_offset
    trunc(list_y / dims.item_height)
  end

  @doc """
  Checks if a point is within a rectangle.
  """
  def in_rect?(x, y, rect_x, rect_y, width, height) do
    x >= rect_x and x <= rect_x + width and y >= rect_y and y <= rect_y + height
  end

  @doc """
  Checks if a point is within the dialog bounds (in dialog-local coordinates).
  """
  def in_dialog?(%__MODULE__{dimensions: dims}, local_x, local_y) do
    local_x >= 0 and local_x <= dims.dialog_width and
    local_y >= 0 and local_y <= dims.dialog_height
  end

  @doc """
  Gets the confirm button bounds (in dialog-local coordinates).
  """
  def confirm_button_bounds(%__MODULE__{dimensions: dims}) do
    {dims.dialog_width - 90, dims.dialog_height - 50,
     dims.button_width, dims.button_height}
  end

  @doc """
  Whether the dialog draws a Cancel button (`cancel_label: false` draws none).
  """
  def cancel_button?(%__MODULE__{cancel_label: label}), do: label != false

  @doc """
  Gets the cancel button bounds (in dialog-local coordinates).
  """
  def cancel_button_bounds(%__MODULE__{dimensions: dims}) do
    {dims.dialog_width - 180, dims.dialog_height - 50,
     dims.button_width, dims.button_height}
  end

  @doc """
  Gets the display name for an item.
  """
  def item_name(%__MODULE__{item_key: key}, item) when is_map(item) do
    Map.get(item, key, "")
  end
  def item_name(_, item) when is_binary(item), do: item
  def item_name(_, _), do: ""

  @doc """
  Gets the description for an item.
  """
  def item_description(%__MODULE__{item_description_key: key}, item) when is_map(item) do
    Map.get(item, key, "")
  end
  def item_description(_, _), do: ""

  # Private helpers

  defp get_size(%Frame{size: %{width: w, height: h}}), do: {w, h}
  defp get_size(%{size: {w, h}}), do: {w, h}
  defp get_size(%{size: %{width: w, height: h}}), do: {w, h}
  defp get_size(frame) when is_map(frame) do
    case frame[:size] do
      {w, h} -> {w, h}
      %{width: w, height: h} -> {w, h}
      _ -> {800, 600}
    end
  end
end
