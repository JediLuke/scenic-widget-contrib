defmodule ScenicWidgets.DisplayText do
  @moduledoc """
  Text as it is DRAWN on one line. A file name may hold a newline or a tab;
  drawn raw, the newline broke the name over two lines (a tree row ran under
  the next one) and the tab was a missing-glyph box (QA B-338). Each control
  character is drawn as its Unicode Control Picture instead (`\\n` → `␊`,
  `\\t` → `␉`, DEL → `␡`), one on one line. Only the drawing changes: the
  name or path itself is never touched.
  """

  @doc """
  `text` with every C0 control character and DEL replaced by its Control
  Picture. Works byte-wise, so a name that is not valid UTF-8 passes through
  (a control character is always a single byte in UTF-8).
  """
  def visible(text) when is_binary(text),
    do: String.replace(text, ~r/[\x00-\x1F\x7F]/, &picture/1)

  defp picture(<<0x7F>>), do: "␡"
  defp picture(<<c>>), do: <<0x2400 + c::utf8>>

  # Codepoints the driver draws with no advance: the joiners, the BOM and
  # zero-width space, and the combining diacritical marks.
  @zero_width [0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF]

  @doc """
  How many cells `text` takes in a monospace font as the driver draws it:
  one per codepoint with width, not one per grapheme. A ZWJ family is one
  grapheme drawn as three boxes; 👍🏽 and a flag are one grapheme drawn as
  two (QA B-379). Bytes that are not valid UTF-8 take a cell each.
  """
  def cells(text) when is_binary(text),
    do: text |> String.codepoints() |> Enum.count(&draws?/1)

  defp draws?(<<cp::utf8>>) when cp in @zero_width or cp in 0x0300..0x036F, do: false
  defp draws?(_), do: true
end
