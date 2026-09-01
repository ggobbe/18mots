import dixhuit_mots/archive
import dixhuit_mots/browser
import dixhuit_mots/game
import dixhuit_mots/puzzle
import dixhuit_mots/storage.{
  type ActiveAttempt, type StoredResult, StoredResult,
}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/string
import lustre
import lustre/attribute
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/event

const github_url = "https://github.com/ggobbe/18mots"

type Screen {
  Loading
  Welcome
  Playing
  Results
  Archive
  LoadError
}

type Model {
  Model(
    screen: Screen,
    today: String,
    date: String,
    word_bank: Option(puzzle.WordBank),
    game: Option(game.Model),
    timer_token: Int,
    easy_mode_preference: Bool,
    results: List(StoredResult),
    active_attempt: Option(ActiveAttempt),
    last_result: Option(StoredResult),
    next_countdown: String,
    feedback: String,
    load_error: String,
  )
}

type Message {
  WordBankLoaded(Result(puzzle.WordBank, String))
  StorageLoaded(Result(List(StoredResult), Nil))
  ActiveAttemptLoaded(Result(ActiveAttempt, Nil))
  EasyModeLoaded(Bool)
  TryResumeActiveAttempt
  UserStartedToday
  UserChangedEasyMode(Bool)
  UserOpenedArchive
  UserOpenedWelcome
  UserSelectedArchiveDate(String)
  GameProducedMessage(game.Message)
  UserPressedKey(String)
  NextCountdownTicked(String)
  UserSharedResult(StoredResult)
  ShareFinished(Result(String, String))
  RetryLoading
}

pub fn main() {
  let today = browser.today_in_paris()
  let app = lustre.application(init, update, view)
  let assert Ok(_) = lustre.start(app, "#app", initial_model(today))

  Nil
}

fn initial_model(today: String) -> Model {
  Model(
    screen: Loading,
    today:,
    date: today,
    word_bank: None,
    game: None,
    timer_token: 0,
    easy_mode_preference: False,
    results: [],
    active_attempt: None,
    last_result: None,
    next_countdown: "--:--:--",
    feedback: "",
    load_error: "",
  )
}

fn init(model: Model) -> #(Model, Effect(Message)) {
  #(
    model,
    effect.batch([
      load_word_bank(),
      load_results(),
      load_active_attempt(),
      load_easy_mode(),
      listen_for_keys(),
      listen_for_next_countdown(),
    ]),
  )
}

fn update(model: Model, message: Message) -> #(Model, Effect(Message)) {
  case message {
    WordBankLoaded(Ok(bank)) -> #(
      Model(..model, screen: Welcome, word_bank: Some(bank)),
      resume_active_attempt(),
    )

    WordBankLoaded(Error(reason)) -> #(
      Model(
        ..model,
        screen: LoadError,
        load_error: "Impossible de charger les mots : " <> reason,
      ),
      effect.none(),
    )

    StorageLoaded(Ok(results)) -> #(Model(..model, results:), effect.none())
    StorageLoaded(Error(_)) -> #(model, effect.none())
    ActiveAttemptLoaded(Ok(attempt)) -> #(
      Model(..model, active_attempt: Some(attempt)),
      resume_active_attempt(),
    )
    ActiveAttemptLoaded(Error(_)) -> #(model, effect.none())
    EasyModeLoaded(easy_mode) -> #(Model(..model, easy_mode_preference: easy_mode), effect.none())
    TryResumeActiveAttempt -> try_resume_active_attempt(model)
    UserStartedToday -> start_game(model, model.today)
    UserChangedEasyMode(easy_mode) -> #(
      Model(..model, easy_mode_preference: easy_mode),
      save_easy_mode(easy_mode),
    )
    UserOpenedArchive -> #(
      Model(..model, screen: Archive, feedback: ""),
      effect.none(),
    )
    UserOpenedWelcome -> #(
      Model(..model, screen: Welcome, game: None, feedback: ""),
      effect.none(),
    )
    UserSelectedArchiveDate(date) -> start_game(model, date)
    GameProducedMessage(message) -> update_game(model, message)
    UserPressedKey(key) -> update_game(model, game.UserPressedKey(key))
    NextCountdownTicked(countdown) -> #(
      Model(..model, next_countdown: countdown),
      effect.none(),
    )
    UserSharedResult(result) -> #(
      Model(..model, feedback: ""),
      share_result(result),
    )
    ShareFinished(Ok(feedback)) -> #(Model(..model, feedback:), effect.none())
    ShareFinished(Error(_)) -> #(
      Model(..model, feedback: "Impossible de partager le résultat."),
      effect.none(),
    )
    RetryLoading -> #(
      Model(..model, screen: Loading, load_error: ""),
      load_word_bank(),
    )
  }
}

fn try_resume_active_attempt(model: Model) -> #(Model, Effect(Message)) {
  case model.screen, model.word_bank, model.active_attempt {
    Welcome, Some(_), Some(attempt) -> start_game(model, attempt.date)
    _, _, _ -> #(model, effect.none())
  }
}

fn start_game(model: Model, date: String) -> #(Model, Effect(Message)) {
  case puzzle.is_available_date(date, model.today) {
    False -> #(
      Model(
        ..model,
        feedback: "Choisissez une date entre le "
          <> puzzle.release_date
          <> " et aujourd'hui.",
      ),
      effect.none(),
    )
    True ->
      case find_result(model.results, date) {
        Some(result) -> #(
          Model(
            ..model,
            screen: Results,
            date:,
            last_result: Some(result),
            feedback: "",
          ),
          effect.none(),
        )
        None ->
          case model.word_bank {
            None -> #(Model(..model, screen: Loading), load_word_bank())
            Some(bank) ->
              case puzzle.generate(bank, date, model.today) {
                Error(reason) -> #(
                  Model(..model, screen: LoadError, load_error: reason),
                  effect.none(),
                )
                Ok(rounds) -> {
                  let timer_token = model.timer_token + 1
                  let #(game, game_effect) =
                    game.init(
                      date,
                      rounds,
                      model.active_attempt,
                      model.easy_mode_preference,
                      timer_token,
                    )
                  #(
                    Model(
                      ..model,
                      screen: Playing,
                      date:,
                      game: Some(game),
                      timer_token:,
                      last_result: None,
                      feedback: "",
                    ),
                    effect.map(game_effect, GameProducedMessage),
                  )
                }
              }
          }
      }
  }
}

fn update_game(
  model: Model,
  message: game.Message,
) -> #(Model, Effect(Message)) {
  case model.screen, model.game {
    Playing, Some(current_game) -> {
      let #(next_game, game_effect) = game.update(current_game, message)
      case game.completion(next_game) {
        None -> #(
          Model(
            ..model,
            game: Some(next_game),
            timer_token: game.timer_token(next_game),
          ),
          effect.map(game_effect, GameProducedMessage),
        )
        Some(completion) -> finish_game(model, next_game, completion)
      }
    }
    _, _ -> #(model, effect.none())
  }
}

fn finish_game(
  model: Model,
  finished_game: game.Model,
  completion: game.Completion,
) -> #(Model, Effect(Message)) {
  let game.Completion(score:, points:, failed_target:, easy_mode:) = completion
  let result =
    StoredResult(date: model.date, score:, points:, failed_target:, easy_mode:)
  let results = upsert_result(model.results, result)
  let next =
    Model(
      ..model,
      screen: Results,
      game: Some(finished_game),
      timer_token: game.timer_token(finished_game),
      results:,
      last_result: Some(result),
      feedback: "",
    )

  #(next, effect.batch([save_results(results), clear_active_attempt()]))
}

fn find_result(
  results: List(StoredResult),
  date: String,
) -> Option(StoredResult) {
  case results {
    [] -> None
    [result, ..rest] ->
      case result.date == date {
        True -> Some(result)
        False -> find_result(rest, date)
      }
  }
}

fn upsert_result(
  results: List(StoredResult),
  replacement: StoredResult,
) -> List(StoredResult) {
  case results {
    [] -> [replacement]
    [result, ..rest] ->
      case result.date == replacement.date {
        True -> [replacement, ..rest]
        False -> [result, ..upsert_result(rest, replacement)]
      }
  }
}

fn view(model: Model) -> Element(Message) {
  html.main(
    [
      attribute.class("app-shell"),
      attribute.aria_label("18 Mots"),
    ],
    [
      html.header([attribute.class("app-header")], [
        html.button(
          [
            attribute.class("wordmark"),
            attribute.type_("button"),
            event.on_click(UserOpenedWelcome),
          ],
          [html.text("18 Mots")],
        ),
        html.p([attribute.class("header-date")], [html.text(header_date(model))]),
      ]),
      view_screen(model),
    ],
  )
}

fn header_date(model: Model) -> String {
  case model.screen {
    Playing | Results -> model.date
    _ -> model.today
  }
}

fn view_screen(model: Model) -> Element(Message) {
  case model.screen {
    Loading -> view_loading()
    Welcome -> view_welcome(model)
    Playing ->
      case model.game {
        Some(game) -> game.view(game) |> element.map(GameProducedMessage)
        None ->
          view_load_error(Model(..model, load_error: "Le défi est incomplet."))
      }
    Results -> view_results(model)
    Archive -> view_archive(model)
    LoadError -> view_load_error(model)
  }
}

fn view_loading() -> Element(Message) {
  html.section([attribute.class("centered-screen")], [
    html.div([attribute.class("loading-mark")], [html.text("18")]),
    html.p([attribute.class("muted")], [html.text("Préparation des mots…")]),
  ])
}

fn view_welcome(model: Model) -> Element(Message) {
  let played_today = find_result(model.results, model.today)

  html.section([attribute.class("welcome-screen")], [
    html.div([attribute.class("welcome-number")], [html.text("18")]),
    case played_today {
      None ->
        html.div([attribute.class("welcome-unplayed")], [
          html.p([attribute.class("eyebrow")], [html.text("Défi quotidien")]),
          html.h1([], [html.text("Remettez les lettres dans l'ordre.")]),
          html.p([attribute.class("welcome-copy")], [
            html.text("Dix-huit mots à retrouver."),
            html.br([]),
            html.text("Trente secondes par mot."),
          ]),
          html.button(
            [
              attribute.class("primary-action"),
              attribute.type_("button"),
              event.on_click(UserStartedToday),
            ],
            [html.text("Jouer aujourd'hui")],
          ),
          view_easy_mode_control(model.easy_mode_preference),
        ])
      Some(result) ->
        html.div([attribute.class("played-today")], [
          html.p([attribute.class("played-today-label")], [
            html.text("Défi du jour terminé"),
          ]),
          html.p([attribute.class("played-today-copy")], [
            html.text(
              "Vous avez survécu à "
              <> int.to_string(result.score)
              <> " mots sur 18.",
            ),
          ]),
          view_home_failed_target(result),
          html.p([attribute.class("played-today-next")], [
            html.text("Le prochain défi dans " <> model.next_countdown),
          ]),
          view_completed_actions(result),
          html.p([attribute.class("feedback"), attribute.aria_live("polite")], [
            html.text(model.feedback),
          ]),
        ])
    },
    view_stats(model.results),
    html.div([attribute.class("home-links")], [
      html.a(
        [
          attribute.class("home-link"),
          attribute.href("https://18words.com/"),
          attribute.hreflang("en"),
        ],
        [html.text("Version originale")],
      ),
      html.a(
        [attribute.class("home-link"), attribute.href(github_url)],
        [html.text("GitHub")],
      ),
    ]),
  ])
}

fn view_home_failed_target(result: StoredResult) -> Element(Message) {
  case result.failed_target {
    None -> html.text("")
    Some(target) ->
      html.p([attribute.class("played-today-target")], [
        html.text("Mot manqué : "),
        html.span([], [html.text(string.uppercase(target))]),
      ])
  }
}

fn view_easy_mode_control(easy_mode: Bool) -> Element(Message) {
  html.div([attribute.class("easy-mode")], [
    html.label([attribute.class("easy-mode-control")], [
      html.input([
        attribute.type_("checkbox"),
        attribute.checked(easy_mode),
        event.on_check(UserChangedEasyMode),
      ]),
      html.text(" Mode facile"),
    ]),
    html.p([attribute.class("easy-mode-copy")], [
      html.text("Trois mélanges par mot et des indices à 18 puis 9 secondes."),
    ]),
  ])
}

fn view_results(model: Model) -> Element(Message) {
  case model.last_result {
    None -> view_welcome(Model(..model, screen: Welcome))
    Some(result) ->
      html.section([attribute.class("result-screen")], [
        html.p([attribute.class("eyebrow")], [html.text(result.date)]),
        html.div([attribute.class("result-score")], [
          html.strong([], [html.text(int.to_string(result.score))]),
          html.span([], [html.text("/18")]),
        ]),
        html.h1([], [html.text(result_heading(result))]),
        html.p([attribute.class("result-copy")], [
          html.text(result_copy(result)),
        ]),
        view_easy_mode_label(result.easy_mode),
        view_failed_target(result),
        view_completed_actions(result),
        html.p([attribute.class("feedback"), attribute.aria_live("polite")], [
          html.text(model.feedback),
        ]),
        view_stats(model.results),
      ])
  }
}

fn view_completed_actions(result: StoredResult) -> Element(Message) {
  html.div([attribute.class("result-actions")], [
    html.button(
      [
        attribute.class("primary-action"),
        attribute.type_("button"),
        event.on_click(UserSharedResult(result)),
      ],
      [html.text("Partager")],
    ),
    html.button(
      [
        attribute.class("secondary-action"),
        attribute.type_("button"),
        event.on_click(UserOpenedArchive),
      ],
      [html.text("Jouer aux archives")],
    ),
  ])
}

fn view_failed_target(result: StoredResult) -> Element(Message) {
  case result.failed_target {
    None -> html.text("")
    Some(target) ->
      html.p([attribute.class("result-target")], [
        html.text("Le mot était : "),
        html.span([attribute.class("result-target-word")], [
          html.text(string.uppercase(target)),
        ]),
      ])
  }
}

fn view_archive(model: Model) -> Element(Message) {
  html.section([attribute.class("archive-screen")], [
    html.p([attribute.class("eyebrow")], [html.text("Archives")]),
    html.h1([], [html.text("Rejouer un défi passé")]),
    html.p([attribute.class("archive-copy")], [
      html.text("Les 30 derniers défis disponibles, avec vos scores locaux."),
    ]),
    view_easy_mode_control(model.easy_mode_preference),
    html.div([attribute.class("archive-list")], archive_rows(model)),
    html.p([attribute.class("feedback"), attribute.aria_live("polite")], [
      html.text(model.feedback),
    ]),
    html.button(
      [
        attribute.class("text-action"),
        attribute.type_("button"),
        event.on_click(UserOpenedWelcome),
      ],
      [html.text("Retour")],
    ),
  ])
}

fn archive_rows(model: Model) -> List(Element(Message)) {
  let recent_dates = archive.dates(model.today, 30)
  let played_dates = older_played_dates(model.results, recent_dates)

  list.append(recent_dates, played_dates)
  |> list.map(fn(date) { archive_row(date, find_result(model.results, date)) })
}

fn older_played_dates(
  results: List(StoredResult),
  recent_dates: List(String),
) -> List(String) {
  results
  |> list.filter(fn(result) { !list.contains(recent_dates, result.date) })
  |> list.map(fn(result) { result.date })
  |> list.sort(order.reverse(string.compare))
}

fn archive_row(date: String, result: Option(StoredResult)) -> Element(Message) {
  let played = option.is_some(result)

  html.button(
    [
      attribute.classes([
        #("archive-row", True),
        #("archive-row--played", played),
      ]),
      attribute.type_("button"),
      attribute.disabled(played),
      event.on_click(UserSelectedArchiveDate(date)),
    ],
    [
      html.span([attribute.class("archive-row-date")], [html.text(date)]),
      html.span(
        [
          attribute.classes([
            #("archive-row-score", True),
            #("archive-row-score--played", played),
          ]),
        ],
        [html.text(archive_row_label(result))],
      ),
    ],
  )
}

fn archive_row_label(result: Option(StoredResult)) -> String {
  case result {
    Some(result) ->
      int.to_string(result.score)
      <> "/18"
      <> case result.easy_mode {
        True -> " · facile"
        False -> ""
      }
    None -> "À jouer"
  }
}

fn view_easy_mode_label(easy_mode: Bool) -> Element(Message) {
  case easy_mode {
    True -> html.p([attribute.class("easy-mode-label")], [html.text("Mode facile")])
    False -> html.text("")
  }
}

fn view_load_error(model: Model) -> Element(Message) {
  html.section([attribute.class("centered-screen")], [
    html.p([attribute.class("eyebrow")], [html.text("Chargement")]),
    html.h1([], [html.text("Les mots ne sont pas disponibles.")]),
    html.p([attribute.class("muted")], [html.text(model.load_error)]),
    html.button(
      [
        attribute.class("primary-action"),
        attribute.type_("button"),
        event.on_click(RetryLoading),
      ],
      [html.text("Réessayer")],
    ),
  ])
}

fn view_stats(results: List(StoredResult)) -> Element(Message) {
  let total = list.length(results)
  let solved = list.fold(results, 0, fn(total, result) { total + result.score })

  html.div([attribute.class("stats-line")], [
    html.span([], [html.text(int.to_string(total) <> " défi(s) joué(s)")]),
    html.span([], [html.text(int.to_string(solved) <> " mots trouvés")]),
  ])
}

fn result_heading(result: StoredResult) -> String {
  case result.score == 18 {
    True -> "Défi terminé."
    False -> "Temps écoulé."
  }
}

fn result_copy(result: StoredResult) -> String {
  case result.score == 18 {
    True -> "Vous avez survécu aux dix-huit mots."
    False ->
      "Vous avez résolu "
      <> int.to_string(result.score)
      <> " mot(s) avant la fin du temps."
  }
}

fn share_result(result: StoredResult) -> Effect(Message) {
  use dispatch <- effect.from
  let text =
    "J’ai trouvé "
    <> int.to_string(result.score)
    <> " mots sur 18"
    <> case result.easy_mode {
      True -> " en mode facile"
      False -> ""
    }
    <> ". Joue à 18 Mots !"

  browser.share(text, "https://18mots.com/", fn(result) {
    dispatch(ShareFinished(result))
  })
}

fn load_word_bank() -> Effect(Message) {
  use dispatch <- effect.from
  browser.load_word_bank(fn(result) {
    dispatch(
      WordBankLoaded(case result {
        Ok(contents) -> puzzle.parse_word_bank(contents)
        Error(reason) -> Error(reason)
      }),
    )
  })
}

fn load_results() -> Effect(Message) {
  use dispatch <- effect.from
  browser.load_results(fn(result) {
    dispatch(
      StorageLoaded(case result {
        Ok(serialized) -> storage.decode_results(serialized)
        Error(_) -> Error(Nil)
      }),
    )
  })
}

fn load_active_attempt() -> Effect(Message) {
  use dispatch <- effect.from
  browser.load_active_attempt(fn(result) {
    dispatch(
      ActiveAttemptLoaded(case result {
        Ok(serialized) -> storage.decode_active_attempt(serialized)
        Error(_) -> Error(Nil)
      }),
    )
  })
}

fn save_results(results: List(StoredResult)) -> Effect(message) {
  use _ <- effect.from
  browser.save_results(storage.encode_results(results))
}

fn clear_active_attempt() -> Effect(message) {
  use _ <- effect.from
  browser.clear_active_attempt()
}

fn resume_active_attempt() -> Effect(Message) {
  use dispatch <- effect.from
  dispatch(TryResumeActiveAttempt)
}

fn load_easy_mode() -> Effect(Message) {
  use dispatch <- effect.from
  browser.load_easy_mode(fn(easy_mode) { dispatch(EasyModeLoaded(easy_mode)) })
}

fn save_easy_mode(easy_mode: Bool) -> Effect(message) {
  use _ <- effect.from
  browser.save_easy_mode(easy_mode)
}

fn listen_for_keys() -> Effect(Message) {
  use dispatch <- effect.from
  browser.listen_for_keys(fn(key) { dispatch(UserPressedKey(key)) })
}

fn listen_for_next_countdown() -> Effect(Message) {
  use dispatch <- effect.from
  browser.listen_for_next_countdown(fn(countdown) {
    dispatch(NextCountdownTicked(countdown))
  })
}
