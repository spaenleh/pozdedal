# Script for populating the database. You can run it as:
#
#     mix run priv/repo/seeds.exs
#
# Inside the script, you can read and write to any of your
# repositories directly:
#
#     Pozdedal.Repo.insert!(%Pozdedal.SomeSchema{})
#
# We recommend using the bang functions (`insert!`, `update!`
# and so on) as they will fail if something goes wrong.

# The original card set, imported once.
case Pozdedal.Catalog.get_card_set_by_name("Original") do
  {:ok, _set} ->
    IO.puts("Card set \"Original\" already present")

  {:error, _} ->
    {:ok, set} = Pozdedal.Catalog.import_file(Pozdedal.Engine.CardSetFile.original_path())
    IO.puts("Imported card set \"#{set.name}\"")
end
