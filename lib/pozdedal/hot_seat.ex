defmodule Pozdedal.HotSeat do
  @moduledoc """
  In-memory store for local hot-seat games, so a page reload or a LiveView
  reconnect finds the game again. Games are lost when the server restarts and
  dropped after a day without a move.

  An entry is the game, the set of players the computer plays for and the
  level it plays them at.
  """

  use GenServer

  alias Pozdedal.Engine.Game

  @table __MODULE__
  @max_idle :timer.hours(24)
  @sweep_every :timer.hours(1)

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @type entry :: %{
          game: Game.t(),
          bots: MapSet.t(Game.player()),
          bot_level: Pozdedal.Engine.Bot.level()
        }

  @doc "Stores a new game and returns its id."
  @spec create(Game.t(), MapSet.t(Game.player()), Pozdedal.Engine.Bot.level()) :: String.t()
  def create(%Game{} = game, bots \\ MapSet.new(), bot_level \\ :casual) do
    id = 9 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
    :ets.insert(@table, {id, %{game: game, bots: bots, bot_level: bot_level}, now()})
    id
  end

  @spec fetch(String.t()) :: {:ok, entry()} | :error
  def fetch(id) do
    case :ets.lookup(@table, id) do
      [{^id, entry, _at}] -> {:ok, entry}
      [] -> :error
    end
  end

  @doc "Replaces the game of an existing entry."
  @spec put(String.t(), Game.t()) :: :ok
  def put(id, %Game{} = game) do
    case fetch(id) do
      {:ok, entry} ->
        :ets.insert(@table, {id, %{entry | game: game}, now()})

      :error ->
        :ets.insert(@table, {id, %{game: game, bots: MapSet.new(), bot_level: :casual}, now()})
    end

    :ok
  end

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    schedule_sweep()
    {:ok, nil}
  end

  @impl true
  def handle_info(:sweep, state) do
    cutoff = now() - @max_idle
    :ets.select_delete(@table, [{{:_, :_, :"$1"}, [{:<, :"$1", cutoff}], [true]}])
    schedule_sweep()
    {:noreply, state}
  end

  defp schedule_sweep, do: Process.send_after(self(), :sweep, @sweep_every)

  defp now, do: System.monotonic_time(:millisecond)
end
