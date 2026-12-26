defmodule ScenicWidgets.PaneLook do
  @moduledoc """
  What the panes that share a sidebar have in common to look at: a title in small
  type with a close at the right, a gear with a panel of settings under it, and
  the triangles that open things. `ScenicWidgets.SearchPane` and a
  `ScenicWidgets.RowPane` with a title are both drawn from here, and so are one
  family.

  Pure drawing and arithmetic. A rectangle is `%{x:, y:, w:, h:}`, and a theme has
  the keys of SearchPane's.
  """

  alias Scenic.Primitives
  alias ScenicWidgets.Menu.Dropdown

  @radius 3
  @cog_teeth 8

  # How wide the panel of settings is, as a fraction of the pane. Narrower than
  # the pane itself, so its edges land inside rather than on the pane's own: a
  # panel exactly as wide as what is behind it does not look like a panel.
  @settings_width_ratio 0.86

  # Air inside that panel: IconMenu's dropdown_padding, because these are the same
  # kind of object and should not disagree about their margins.
  @settings_pad 4

  # ── Where things are ─────────────────────────────────────────────────────

  @doc "A square control on a bar: a gear, an arrow."
  def button_size(theme), do: round(theme.row_height * 0.9)

  @doc "The close, at the right of the title of a pane this wide."
  def close_rect(theme, width) do
    size = button_size(theme) + 2
    %{x: width - theme.padding - size, y: theme.padding - 4, w: size, h: size}
  end

  @doc "Where what is under the title begins."
  def under_title(theme), do: theme.padding + theme.row_height + 8

  def settings_pad, do: @settings_pad

  @doc """
  Where the panel of settings hangs, `{x, y, width}`, off a gear whose middle is at
  `centre`: a third of it to the left, two thirds to the right.

  Flush with the pane's own edges it read as part of the pane; like this it reads
  as something in front of it, hanging from the control that opened it. And there
  is room for a scrollbar if the panel is going to have one, which the labels
  could not spare.
  """
  def settings_anchor(rows, theme, pane_width, centre, top, max_height) do
    bar = Dropdown.bar_lane(rows, dropdown_theme(theme), max_height)
    width = round(pane_width * @settings_width_ratio) + bar
    {round(centre - width / 3), top, width}
  end

  @doc """
  A pane's theme, said in the words a menu dropdown uses.

  The pane and the menubar name their colours differently, one talking about panes
  and rows and the other about dropdowns and items, and the panel needs the second.
  """
  def dropdown_theme(theme) do
    %{
      font: theme.font,
      dropdown_bg: theme.header_background,
      dropdown_border: Map.get(theme, :menu_border, theme.border),
      dropdown_padding: @settings_pad,
      dropdown_item_height: theme.row_height,
      dropdown_font_size: theme.small_font_size,
      dropdown_divider_height: 13,
      dropdown_column_gap: 24,
      # The choice a select has now, in its opened list.
      button_background: theme.button_background,
      # What IconMenu lights ITS rows with, the accent, supplied by the host so the
      # two panels cannot drift apart. Two dead ends worth recording: the pane's
      # `row_hover` is the same colour as this panel's own background and lit
      # nothing at all, and a DAMPED accent was tried across every palette and
      # rejected on sight. The row under the pointer is the one thing in an open
      # menu you are addressing; quieter is not better.
      item_hover_bg: Map.get(theme, :menu_row_hover, theme.button_active),
      item_text_color: theme.text,
      item_hover_text_color: Map.get(theme, :menu_row_hover_text, theme.button_text)
    }
  end

  # ── Drawing ──────────────────────────────────────────────────────────────

  @doc "What the title of a pane is drawn with, for `Primitives.text/3`."
  def title_opts(theme) do
    [
      translate: {theme.padding, theme.padding + theme.row_height - 6},
      fill: theme.heading,
      font: theme.font,
      font_size: theme.small_font_size
    ]
  end

  @doc "A control lit under the pointer, or because what it opened is open."
  def light(graph, rect, fill),
    do:
      Primitives.rrect(graph, {rect.w, rect.h, @radius}, fill: fill, translate: {rect.x, rect.y})

  @doc """
  The close, in the colours of a menu's row while the pointer is on it. A pane's
  `row_hover` will not do: on many a header it is the header's own colour.
  """
  def close(graph, rect, false, theme), do: cross(graph, rect, theme)

  def close(graph, rect, true, theme) do
    %{item_hover_bg: fill, item_hover_text_color: colour} = dropdown_theme(theme)
    graph |> light(rect, fill) |> cross(rect, %{text: colour})
  end

  @doc """
  The close, drawn rather than typed: a text "×" cannot be made to line up in a
  box, and this one needs to be the size of the closes on the tabs.
  """
  def cross(graph, rect, theme) do
    {cx, cy, r} = {rect.x + rect.w / 2, rect.y + rect.h / 2, 5}

    graph
    |> Primitives.line({{cx - r, cy - r}, {cx + r, cy + r}},
      stroke: {1.8, theme.text},
      cap: :round
    )
    |> Primitives.line({{cx + r, cy - r}, {cx - r, cy + r}},
      stroke: {1.8, theme.text},
      cap: :round
    )
  end

  @doc """
  The gear. DRAWN, not typed: IBM Plex Mono has no U+2699, and Scenic draws a
  missing glyph as an empty box. A ring with spokes standing out of it, which is
  what a gear is at this size; teeth as rotated rectangles come out as mush.
  """
  def gear(graph, rect, open?, theme) do
    {cx, cy} = {rect.x + rect.w / 2, rect.y + rect.h / 2}
    colour = if open?, do: theme.text, else: theme.dim_text

    graph
    |> Primitives.circle(5, stroke: {1.6, colour}, translate: {cx, cy})
    |> cog_teeth(cx, cy, colour)
    |> Primitives.circle(1.6, fill: colour, translate: {cx, cy})
  end

  defp cog_teeth(graph, cx, cy, colour) do
    Enum.reduce(0..(@cog_teeth - 1), graph, fn i, g ->
      angle = i * 2 * :math.pi() / @cog_teeth
      {dx, dy} = {:math.cos(angle), :math.sin(angle)}

      Primitives.line(
        g,
        {{cx + dx * 5.5, cy + dy * 5.5}, {cx + dx * 8.5, cy + dy * 8.5}},
        stroke: {1.6, colour},
        cap: :round
      )
    end)
  end

  @doc """
  A disclosure triangle: down when open, and to the `shut` side when not. DRAWN,
  for a font may not have it, and an empty box where the triangle should be is
  worse than no triangle at all.
  """
  def caret(graph, cx, cy, open?, colour, shut \\ :right) do
    r = 3.5

    points =
      cond do
        open? -> {{cx - r, cy - r / 2}, {cx + r, cy - r / 2}, {cx, cy + r}}
        shut == :left -> {{cx + r / 2, cy - r}, {cx - r, cy}, {cx + r / 2, cy + r}}
        true -> {{cx - r / 2, cy - r}, {cx + r, cy}, {cx - r / 2, cy + r}}
      end

    Primitives.triangle(graph, points, fill: colour)
  end
end
