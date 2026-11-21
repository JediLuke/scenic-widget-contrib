defmodule ScenicWidgets.SearchPaneSemanticIdTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.SearchPane

  # Quillex B-100: a result 276 characters deep raised SystemLimitError while
  # the pane registered its rows, and the pane died with the query in it.
  @deep Enum.map_join(0..15, "/", &"package_level_#{&1}") <> "/Deep.java"

  test "a name that fits is exactly the atom it always was" do
    assert SearchPane.path_atom("search_pane_file_notes.txt") == :"search_pane_file_notes.txt"
  end

  test "a name too long for an atom still becomes one, keeping its start and its end" do
    name = "search_pane_match_12_3_" <> @deep
    assert String.length(name) > 255

    atom = SearchPane.path_atom(name)
    text = Atom.to_string(atom)

    assert String.length(text) == 255
    assert String.starts_with?(text, "search_pane_match_12_3_")
    assert String.ends_with?(text, "package_level_15/Deep.java")
  end

  test "two long names that differ only in the middle stay apart" do
    a = "search_pane_dir_" <> String.replace(@deep, "level_7", "level_X")
    b = "search_pane_dir_" <> @deep

    refute SearchPane.path_atom(a) == SearchPane.path_atom(b)
  end

  test "a long name of non-ASCII letters is counted in characters, not bytes" do
    name = "search_pane_dir_" <> String.duplicate("ünïcödé/", 40)
    assert String.length(Atom.to_string(SearchPane.path_atom(name))) == 255
  end
end
