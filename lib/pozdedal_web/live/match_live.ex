defmodule PozdedalWeb.MatchLive do
  @moduledoc """
  An online match at `/g/:code`: the lobby (invite link, seats, start), then
  the game. Seated players see their own hand; anyone else watches. Every
  viewer follows the match over PubSub.
  """

  use PozdedalWeb, :live_view

  import PozdedalWeb.GameComponents

  alias Pozdedal.Engine.Game
  alias Pozdedal.{Play, Settings}
  alias Pozdedal.Play.Server
  alias PozdedalWeb.Guest

  @impl true
  def mount(%{"code" => code}, _session, socket) do
    case Play.get_match_by_code(String.upcase(code), load: [seats: :player]) do
      {:ok, match} ->
        if connected?(socket), do: Play.subscribe(match.id)

        {:ok,
         socket
         |> assign(
           page_title: "Game #{match.code}",
           name_form: to_form(%{"nickname" => ""}, as: :guest)
         )
         |> put_match(match)
         |> init_recaps()
         |> init_turn()}

      {:error, _} ->
        {:ok,
         socket
         |> put_flash(:error, "No game with the code #{code}.")
         |> push_navigate(to: ~p"/")}
    end
  end

  defp put_match(socket, match) do
    player = socket.assigns.current_player
    seated? = player != nil and Enum.any?(match.seats, &(&1.player_id == player.id))

    game =
      with true <- match.status != :lobby,
           {:ok, game} <- Server.game(match.id) do
        game
      else
        _ -> nil
      end

    settings = Settings.parse(match.settings)

    assign(socket,
      match: match,
      names: Play.names(match),
      bots: for(seat <- match.seats, seat.player.bot, into: MapSet.new(), do: seat.player_id),
      me: if(seated?, do: player.id),
      settings: settings,
      settings_form: to_form(Settings.to_map(settings), as: :settings),
      game: game
    )
  end

  defp reload(socket) do
    {:ok, match} = Play.get_match(socket.assigns.match.id, load: [seats: :player])
    put_match(socket, match)
  end

  # -- lobby ------------------------------------------------------------------

  @impl true
  def handle_event("join", params, socket) do
    with {:ok, socket} <- ensure_player(socket, params),
         {:ok, _seat} <- Play.join(socket.assigns.match, socket.assigns.current_player) do
      {:noreply, socket |> clear_flash() |> reload()}
    else
      {:error, message} when is_binary(message) -> {:noreply, put_flash(socket, :error, message)}
      {:error, error} -> {:noreply, put_flash(socket, :error, error_message(error))}
    end
  end

  def handle_event("leave", _params, socket) do
    case Play.leave(socket.assigns.match, socket.assigns.current_player) do
      :ok -> {:noreply, socket |> clear_flash() |> reload()}
      {:error, error} -> {:noreply, put_flash(socket, :error, error_message(error))}
    end
  end

  def handle_event("configure", %{"settings" => params}, socket) do
    case Play.configure(socket.assigns.match, socket.assigns.current_player, params) do
      {:ok, _match} -> {:noreply, socket |> clear_flash() |> reload()}
      {:error, error} -> {:noreply, put_flash(socket, :error, error_message(error))}
    end
  end

  def handle_event("add_bot", _params, socket) do
    case Play.add_bot(socket.assigns.match, socket.assigns.current_player) do
      {:ok, _seat} -> {:noreply, socket |> clear_flash() |> reload()}
      {:error, error} -> {:noreply, put_flash(socket, :error, error_message(error))}
    end
  end

  def handle_event("remove_bot", %{"id" => bot_id}, socket) do
    case Play.remove_bot(socket.assigns.match, socket.assigns.current_player, bot_id) do
      :ok -> {:noreply, socket |> clear_flash() |> reload()}
      {:error, error} -> {:noreply, put_flash(socket, :error, error_message(error))}
    end
  end

  def handle_event("start", _params, socket) do
    case Play.start(socket.assigns.match, socket.assigns.current_player) do
      {:ok, _match} -> {:noreply, socket |> clear_flash() |> reload()}
      {:error, error} -> {:noreply, put_flash(socket, :error, error_message(error))}
    end
  end

  # -- game -------------------------------------------------------------------

  def handle_event(event, params, %{assigns: %{me: me, game: %Game{}}} = socket)
      when me != nil do
    if event in turn_events() do
      case handle_turn_event(event, params, socket) do
        {:ui, socket} -> {:noreply, clear_flash(socket)}
        {:move, move} -> {:noreply, play(socket, move)}
        {:error, message} -> {:noreply, put_flash(socket, :error, message)}
      end
    else
      {:noreply, socket}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp play(socket, move) do
    case Server.play(socket.assigns.match.id, socket.assigns.me, move) do
      {:ok, game} -> socket |> clear_flash() |> assign(game: game) |> init_turn()
      {:error, :not_saved} -> put_flash(socket, :error, "The move could not be saved, try again.")
      {:error, reason} -> put_flash(socket, :error, explain(reason))
    end
  end

  @impl true
  def handle_info(:lobby, socket), do: {:noreply, reload(socket)}

  def handle_info({:game, game, {player, move}}, socket) do
    old = socket.assigns.game
    socket = socket |> assign(game: game) |> track_move(old, game, player, move)

    socket =
      if old && turn_key(old) == turn_key(game), do: socket, else: init_turn(socket)

    socket = put_claim_flash(socket, game, socket.assigns.names, move)

    {:noreply, socket}
  end

  defp turn_key(game), do: {Game.current_player(game), game.phase, game.status}

  defp ensure_player(%{assigns: %{current_player: nil}} = socket, params) do
    Guest.register(socket, get_in(params, ["guest", "nickname"]) || "")
  end

  defp ensure_player(socket, _params), do: {:ok, socket}

  defp error_message(:not_host), do: "Only the host can do that."
  defp error_message(%{__exception__: true} = error), do: first_message(error)
  defp error_message(other), do: inspect(other)

  defp first_message(%{errors: [first | _]}), do: first_message(first)
  defp first_message(%{message: message}) when is_binary(message), do: message
  defp first_message(error), do: Exception.message(error)

  # The link as the visitor reached this page (host, scheme and port), so it
  # works behind a proxy or on a LAN address without extra configuration.
  defp invite_url(%{socket: socket, match: match}) do
    path = ~p"/g/#{match.code}"

    case socket.host_uri do
      %URI{host: host} = uri when is_binary(host) -> URI.to_string(%{uri | path: path})
      _ -> url(~p"/g/#{match.code}")
    end
  end

  # -- render -----------------------------------------------------------------

  @impl true
  def render(%{game: nil} = assigns) do
    assigns =
      assign(assigns,
        host?:
          assigns.current_player != nil and assigns.current_player.id == assigns.match.host_id,
        invite_url: invite_url(assigns)
      )

    ~H"""
    <Layouts.app flash={@flash}>
      <div id="lobby" class="mx-auto max-w-xl space-y-6">
        <div class="space-y-1">
          <h1 class="text-3xl font-bold tracking-tight">
            Table <span class="font-mono tracking-widest">{@match.code}</span>
          </h1>
          <p class="text-base-content/70">
            2 to 4 players · waiting for the host to start
          </p>
        </div>

        <div class="toy-panel p-4 space-y-2">
          <p class="text-sm font-semibold">Invite friends with this link</p>
          <div class="flex gap-2">
            <input
              id="invite-url"
              type="text"
              readonly
              value={@invite_url}
              class="input input-sm flex-1 font-mono"
            />
            <button
              id="copy-invite"
              type="button"
              phx-hook=".CopyLink"
              data-url={@invite_url}
              class="btn btn-sm"
            >
              Copy link
            </button>
            <script :type={Phoenix.LiveView.ColocatedHook} name=".CopyLink">
              export default {
                mounted() {
                  this.el.addEventListener("click", () => {
                    navigator.clipboard.writeText(this.el.dataset.url).then(() => {
                      this.el.textContent = "Copied!"
                      setTimeout(() => this.el.textContent = "Copy link", 1500)
                    })
                  })
                }
              }
            </script>
          </div>
        </div>

        <div id="match-settings" class="toy-panel p-4 space-y-2">
          <p class="text-sm font-semibold">Game settings</p>
          <%= if @host? do %>
            <.form for={@settings_form} id="settings-form" phx-change="configure">
              <.settings_fields form={@settings_form} settings={@settings}>
                <:set_picker>
                  <p class="text-sm text-base-content/70">Card set: {@match.card_set_name}</p>
                </:set_picker>
              </.settings_fields>
            </.form>
          <% else %>
            <p id="settings-summary" class="text-base-content/80">
              {if @settings.deck == :set, do: "#{@match.card_set_name} cards · "}{Settings.describe(
                @settings
              )}{if MapSet.size(@bots) > 0,
                do: " · #{Settings.bot_level_label(@settings.bot_level)} bots"}
            </p>
          <% end %>
        </div>

        <ol id="seats" class="space-y-2">
          <li
            :for={seat <- @match.seats}
            id={"seat-#{seat.position}"}
            class="flex items-center gap-3 toy-panel toy-panel-sm px-4 py-3"
          >
            <.icon
              name={if seat.player.bot, do: "hero-cpu-chip", else: "hero-user-circle"}
              class="size-6 text-base-content/60"
            />
            <span class="font-semibold">{seat.player.nickname}</span>
            <span :if={seat.player_id == @match.host_id} class="badge badge-sm">host</span>
            <span :if={seat.player.bot} class="badge badge-sm badge-ghost">bot</span>
            <span :if={seat.player_id == @me} class="text-sm text-base-content/60">(you)</span>
            <button
              :if={@host? and seat.player.bot}
              id={"remove-bot-#{seat.position}"}
              phx-click="remove_bot"
              phx-value-id={seat.player_id}
              class="btn btn-ghost btn-xs ml-auto"
              title="Remove this bot"
            >
              <.icon name="hero-x-mark" class="size-4" />
            </button>
          </li>
          <li
            :for={i <- 1..(4 - length(@match.seats))//1}
            class="flex items-center rounded-xl border border-dashed border-base-300 px-4 py-3 text-base-content/50"
          >
            Free seat
            <button
              :if={@host? and i == 1}
              id="add-bot"
              phx-click="add_bot"
              class="btn btn-ghost btn-xs ml-auto"
            >
              <.icon name="hero-cpu-chip" class="size-4" /> Add a bot
            </button>
          </li>
        </ol>

        <%= cond do %>
          <% @me && @host? -> %>
            <button
              id="start-match"
              phx-click="start"
              class="btn btn-primary w-full"
              disabled={length(@match.seats) < 2}
            >
              {if length(@match.seats) < 2, do: "Waiting for a second player…", else: "Start the game"}
            </button>
          <% @me -> %>
            <div class="flex items-center justify-between gap-2">
              <p class="text-base-content/70">You're in. The host will start the game.</p>
              <button id="leave-match" phx-click="leave" class="btn btn-ghost btn-sm">Leave</button>
            </div>
          <% length(@match.seats) >= 4 -> %>
            <p id="table-full" class="text-base-content/70">The table is full.</p>
          <% @current_player -> %>
            <button id="join-match" phx-click="join" class="btn btn-primary w-full">
              Join as {@current_player.nickname}
            </button>
          <% true -> %>
            <.form for={@name_form} id="join-form" phx-submit="join" class="space-y-2">
              <.input
                field={@name_form[:nickname]}
                label="Your nickname"
                placeholder="e.g. Ariadne"
                maxlength="24"
                required
              />
              <button id="join-match" class="btn btn-primary w-full">Join</button>
            </.form>
        <% end %>
      </div>
    </Layouts.app>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="flex items-baseline justify-between">
        <h1 class="text-lg font-semibold">
          Table <span class="font-mono tracking-widest">{@match.code}</span>
        </h1>
        <span :if={!@me} class="badge">spectating</span>
      </div>
      <.game_table
        game={@game}
        me={@me}
        names={@names}
        bots={@bots}
        recaps={@recaps}
        selected={@selected}
        rotation={@rotation}
        targets={@targets}
      >
        <:game_over_actions>
          <.link navigate={~p"/"} id="back-home" class="btn btn-primary">Back to the start</.link>
        </:game_over_actions>
      </.game_table>
    </Layouts.app>
    """
  end
end
