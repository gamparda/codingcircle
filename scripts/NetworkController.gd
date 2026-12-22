class_name NetworkController
extends Node

const Localization = preload("res://scripts/Localization.gd")
const SessionStore = preload("res://scripts/RoomSessions.gd")
const Protocol = preload("res://scripts/NetworkProtocol.gd")
const PeerAdmission = preload("res://scripts/PeerAdmission.gd")
const ServerReplays = preload("res://scripts/ServerReplays.gd")
const ServerBattle = preload("res://scripts/ServerBattle.gd")
const ServerStats = preload("res://scripts/ServerStats.gd")
const ServerDailyBoard = preload("res://scripts/ServerDailyBoard.gd")
const MetaStats = preload("res://scripts/MetaStats.gd")
const DailyChallenge = preload("res://scripts/DailyChallenge.gd")
const TransportSecurity = preload("res://scripts/net/TransportSecurity.gd")
const AccountFlow = preload("res://scripts/net/AccountFlow.gd")
const RankedFlow = preload("res://scripts/net/RankedFlow.gd")
const CloudFlow = preload("res://scripts/net/CloudFlow.gd")
const TitleFlow = preload("res://scripts/net/TitleFlow.gd")
const MetaFlow = preload("res://scripts/net/MetaFlow.gd")
const Cheats = preload("res://scripts/Cheats.gd")
const CloudSaves = preload("res://scripts/accounts/CloudSaves.gd")
const ReportLog = preload("res://scripts/accounts/ReportLog.gd")
const RankedStats = preload("res://scripts/accounts/RankedStats.gd")
const ServerBackup = preload("res://scripts/ServerBackup.gd")
const AccountStore = preload("res://scripts/accounts/AccountStore.gd")
const GoogleIdToken = preload("res://scripts/accounts/GoogleIdToken.gd")
const ServerReplayShelf = preload("res://scripts/ServerReplayShelf.gd")
const BattleReplay = preload("res://scripts/BattleReplay.gd")
const QuickQueue = preload("res://scripts/QuickQueue.gd")
const SessionFlow = preload("res://scripts/net/SessionFlow.gd")
const ReconnectFlow = preload("res://scripts/net/ReconnectFlow.gd")
const ClientSessionFlow = preload("res://scripts/net/ClientSessionFlow.gd")

signal connection_status(text: String)
signal server_ready
signal meta_stats_received(data: Dictionary)
signal daily_board_received(data: Dictionary)
signal result_report_saved(id: String, sequence: int)
signal daily_score_saved(id: String, date: String, score: int, seconds: float, ruleset: String)
signal replay_code_received(code: String)
signal shared_replay_received(code: String, text: String)
signal recent_replays_received(list: Array)
signal match_found(side: int)
signal snapshot_received(data: Dictionary)
signal combat_events_received(events: Array)
signal opponent_disconnected
signal structure_placement_result(success: bool, error: String)
signal room_created(code: String)
signal room_list_received(data: Dictionary)
signal session_changed(data: Dictionary)
signal session_error(text: String)
signal spectate_started
signal session_closed(text: String)
signal room_join_failed(error: String)
signal latency_updated(milliseconds: int)
signal recovery_changed(data: Dictionary) # {paused, reconnect_remaining}
signal reconnect_status(active: bool, remaining: float)
signal quick_match_status(state: String) # "queued" | "cancelled" | "timeout"

const RECONNECT_GRACE := Protocol.RECONNECT_GRACE
var client_reconnect_token := ""
var client_reconnect_code := ""
var client_reconnecting := false
var client_reconnect_deadline := 0
var client_latency_ms := -1
var latency_ms: int:
	get: return client_latency_ms
var ping_elapsed := 0.0
var ping_sequence := 0
var pending_ping: Dictionary = {}

const DEFAULT_PORT := 7777
const TICK_RATE := ServerBattle.TICK_RATE
const SNAPSHOT_RATE := ServerBattle.SNAPSHOT_RATE
const MAX_REQUESTS_PER_SECOND := PeerAdmission.MAX_REQUESTS_PER_SECOND
const MAX_SNAPSHOT_UNITS := Protocol.MAX_SNAPSHOT_UNITS
const MAX_SNAPSHOT_STRUCTURES := Protocol.MAX_SNAPSHOT_STRUCTURES
const TRANSPORT_MAX_PEERS := Protocol.TRANSPORT_MAX_PEERS
const VALID_UNIT_KINDS := Protocol.VALID_UNIT_KINDS
const VALID_STRUCTURE_KINDS := Protocol.VALID_STRUCTURE_KINDS
const ROOM_LIST_PAGE_SIZE := Protocol.ROOM_LIST_PAGE_SIZE
const ROOM_NAME_LENGTH := Protocol.ROOM_NAME_LENGTH
const ROOM_CODE_LENGTH := Protocol.ROOM_CODE_LENGTH
const ROOM_CODE_ALPHABET := Protocol.ROOM_CODE_ALPHABET
const CONNECTION_TIMEOUT := 4.0
const ROOM_REQUEST_TIMEOUT := 8.0

var registry := MatchRegistry.new()
var battle := ServerBattle.new()
var models: Dictionary:
	get: return battle.models
var replays: ServerReplays:
	get: return battle.replays
var quick_queue := QuickQueue.new()
var stats := ServerStats.new()
var daily_board := ServerDailyBoard.new()
var report_counts: Dictionary = {}
var report_window_started: Dictionary = {}
var shelf := ServerReplayShelf.new()
var accounts := AccountStore.new()
var google := GoogleIdToken.new()
## Per-peer account state on the server; see AccountFlow.
var account_nonces: Dictionary = {}
var verified_subjects: Dictionary = {}
var peer_accounts: Dictionary = {}
var pending_logins: Array = []
var jwks_http: HTTPRequest = null
var jwks_elapsed := 0.0
## Ranked games, cloud saves and reports; see RankedFlow and CloudFlow.
var ranked_queue := QuickQueue.new()
var ranked_matches: Dictionary = {}
## Ranked rooms in their ban phase (room code -> {peers, bans, deadline}) and, while a match starts, the bans.
var ranked_bans: Dictionary = {}
var pending_bans: Dictionary = {}
var last_opponents: Dictionary = {}
var cloud := CloudSaves.new()
var cloud_store_times: Dictionary = {}
var reports := ReportLog.new()
var ranked_stats := RankedStats.new()
## Online matches where a super account used a cheat (match id -> true): never rated, never kept as a replay.
var cheated_matches: Dictionary = {}
## Offline feats waiting for the server to re-simulate them (TitleVerifier jobs, oldest first).
var title_jobs: Array = []
## Session matches being played, for progression: match id -> {"accounts": [side 0, side 1], "mode"}.
var meta_matches: Dictionary = {}
## peer -> time of its last emote (msec).
var emote_times: Dictionary = {}
## Daily copies of the state directory (ServerBackup); empty when the server keeps no files.
var state_dir := ""
var backup_elapsed := 0.0
const BACKUP_CHECK_SECONDS := 600.0
var upload_counts: Dictionary = {}
const MAX_UPLOADS_PER_CONNECTION := 10
const MAX_REPORTS_PER_WINDOW := 40
const REPORT_WINDOW_MSEC := 60000
var rematch_ready: Dictionary:
	get: return battle.rematch_ready
var server_mode := false
const PERSISTENCE_RETRY_SECONDS := 30.0
var persistence_elapsed := 0.0
var allow_test_room_codes := false
var client_in_match := false
var accepting_players := true
var replay_backlog_blocked := false
var admission := PeerAdmission.new()
var request_windows: Dictionary:
	get: return admission.request_windows
var peer_addresses: Dictionary:
	get: return admission.peer_addresses
var address_connection_counts: Dictionary:
	get: return admission.address_connection_counts
var peer_decks: Dictionary = {}
var client_unit_deck: Array = BattleModel.DEFAULT_UNIT_DECK.duplicate()
var client_structure_deck: Array = BattleModel.DEFAULT_STRUCTURE_DECK.duplicate()
var client_connection_state := "idle"
var client_connection_candidates: Array = []
var client_connection_index := -1
var client_connection_port := DEFAULT_PORT
## True only while connected to an official address whose certificate was verified; credentials require it.
var client_transport_verified := false
var client_room_mode := "create"
var client_room_code := ""
var client_room_name := ""
var lobby_pages: Dictionary = {}
var lobby_filters: Dictionary = {}
var live_refresh_elapsed := 0.0
const ROOM_FILTERS := ["all", "waiting", "live"]
var lobby_dirty := false
var lobby_refresh_elapsed := 0.0
var sessions = SessionStore.new()
var session_matches: Dictionary = {}
var join_challenges: Dictionary = {}
var client_session: Dictionary = {}
var client_is_spectator := false
var client_nickname := "플레이어"
var pending_room_password := ""
var client_connection_generation := 0
var client_phase_elapsed := 0.0

func _ready() -> void:
	replays.stats = stats
	replays.shelf = shelf
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)

static func disconnect_message_for_state(state: String) -> String:
	return Localization.text("서버 연결 실패") if state == "connecting" else Localization.text("서버와 연결이 끊어졌습니다")

static func connection_candidates(primary_address: String, fallback_address: String = "") -> Array:
	var candidates: Array = []
	for address in [primary_address.strip_edges(), fallback_address.strip_edges()]:
		if not address.is_empty() and not candidates.has(address):
			candidates.append(address)
	return candidates

func _on_connected_to_server() -> void:
	client_connection_state = "connected"
	client_phase_elapsed = 0.0
	connection_status.emit(Localization.text("서버에 연결됨 · 덱 검증 중..."))
	request_submit_deck.rpc_id(1, client_unit_deck, client_structure_deck)
	server_ready.emit()

static func validate_deck_payload(unit_deck: Array, structure_deck: Array) -> bool:
	return Protocol.validate_deck_payload(unit_deck, structure_deck)

func set_client_deck(unit_deck: Array, structure_deck: Array) -> bool:
	if not validate_deck_payload(unit_deck, structure_deck):
		return false
	client_unit_deck = unit_deck.duplicate()
	client_structure_deck = structure_deck.duplicate()
	return true

func set_room_request(mode: String, code: String = "") -> bool:
	if not ["create", "join", "enter", "lobby", "session"].has(mode):
		return false
	var normalized := code.strip_edges().to_upper()
	if mode in ["join", "enter"] and not is_valid_room_code(normalized):
		return false
	client_room_mode = mode
	client_room_code = normalized
	return true

func _on_connection_failed() -> void:
	if client_reconnecting:
		_schedule_reconnect(); return
	if _retry_next_connection_candidate():
		return
	client_connection_state = "idle"
	connection_status.emit(Localization.text("서버 연결 실패"))

func _on_server_disconnected() -> void:
	if client_connection_state == "idle":
		return
	var previous_state := client_connection_state
	if not client_reconnect_token.is_empty():
		if not client_reconnecting:
			client_reconnecting = true
			client_reconnect_deadline = Time.get_ticks_msec() + int(RECONNECT_GRACE*1000)
		_schedule_reconnect(); return
	if previous_state == "connecting" and _retry_next_connection_candidate():
		return
	client_connection_state = "idle"
	pending_room_password = ""
	client_session.clear()
	join_challenges.clear()
	connection_status.emit(disconnect_message_for_state(previous_state))
	if client_in_match:
		client_in_match = false
		opponent_disconnected.emit()

func start_dedicated_server(port: int = DEFAULT_PORT) -> bool:
	allow_test_room_codes = OS.get_cmdline_user_args().has("--allow-test-room-codes")
	var tls := TransportSecurity.server_options()
	if tls == null:
		return false
	var peer := ENetMultiplayerPeer.new()
	var error := peer.create_server(port, TRANSPORT_MAX_PEERS)
	if error == OK:
		error = peer.host.dtls_server_setup(tls)
	if error != OK:
		peer.close()
		printerr(Localization.text("서버 시작 실패: %s") % error_string(error))
		return false
	multiplayer.multiplayer_peer = peer
	server_mode = true
	print("DEDICATED_SERVER_READY port=%d" % port)
	return true

func connect_to_server(address: String, port: int = DEFAULT_PORT, fallback_address: String = "") -> bool:
	return connect_to_candidates(connection_candidates(address, fallback_address), port)

func connect_to_candidates(candidates: Array, port: int = DEFAULT_PORT) -> bool:
	disconnect_from_server()
	client_connection_candidates = []
	for candidate in candidates:
		var address := String(candidate).strip_edges()
		if not address.is_empty() and not client_connection_candidates.has(address):
			client_connection_candidates.append(address)
	client_connection_index = 0
	client_connection_port = port
	if client_connection_candidates.is_empty():
		connection_status.emit(Localization.text("서버 주소가 비어 있습니다"))
		return false
	return _start_client_attempt(String(client_connection_candidates[0]))

func _start_client_attempt(address: String) -> bool:
	connection_status.emit(Localization.text("%s:%d 연결 중...") % [address, client_connection_port])
	client_connection_state = "connecting"
	client_phase_elapsed = 0.0
	if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	var peer := ENetMultiplayerPeer.new()
	var error := peer.create_client(address, client_connection_port)
	if error == OK:
		error = peer.host.dtls_client_setup(TransportSecurity.client_hostname(address), TransportSecurity.client_options(address))
	client_transport_verified = error == OK and TransportSecurity.is_official_address(address)
	if error != OK:
		if _retry_next_connection_candidate():
			return true
		client_connection_state = "idle"
		connection_status.emit(Localization.text("연결 설정 실패: %s") % error_string(error))
		return false
	multiplayer.multiplayer_peer = peer
	return true

func _retry_next_connection_candidate() -> bool:
	if client_connection_index + 1 >= client_connection_candidates.size():
		return false
	client_connection_index += 1
	var fallback := String(client_connection_candidates[client_connection_index])
	connection_status.emit(Localization.text("연결이 지연되어 다른 서버 주소로 재시도합니다."))
	print("CLIENT_CONNECTION_FALLBACK address=%s" % fallback)
	_start_fallback_if_current.call_deferred(fallback, client_connection_generation)
	return true

func _start_fallback_if_current(address: String, generation: int) -> void:
	if generation == client_connection_generation and client_connection_state == "connecting":
		_start_client_attempt(address)

func disconnect_from_server() -> void:
	var notify_leave := not client_session.is_empty() and client_connection_state not in ["idle","connecting"] and not client_reconnecting
	if notify_leave and multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		request_session_leave.rpc_id(1)
	client_reconnect_token = ""; client_reconnect_code = ""; client_reconnecting = false
	client_latency_ms = -1; pending_ping.clear()
	client_transport_verified = false
	client_connection_generation += 1
	client_in_match = false
	client_is_spectator = false
	client_session.clear()
	pending_room_password = ""
	client_connection_state = "idle"
	client_phase_elapsed = 0.0
	client_connection_candidates.clear()
	client_connection_index = -1
	if notify_leave:
		_close_explicit_transport.call_deferred(client_connection_generation,multiplayer.multiplayer_peer)
	else:
		if multiplayer.multiplayer_peer is ENetMultiplayerPeer: multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()

func _close_explicit_transport(generation: int, leaving_peer: MultiplayerPeer) -> void:
	await get_tree().create_timer(0.15).timeout
	if generation != client_connection_generation or multiplayer.multiplayer_peer != leaving_peer: return
	if multiplayer.multiplayer_peer is ENetMultiplayerPeer: multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()

func set_accepting_players(value: bool) -> void:
	if accepting_players == value:
		return
	accepting_players = value
	if not accepting_players:
		for peer_id in multiplayer.get_peers():
			if peer_should_disconnect_for_drain(int(peer_id)):
				_disconnect_peer(int(peer_id))

func peer_should_disconnect_for_drain(peer_id: int) -> bool:
	var session := sessions.room_for(peer_id)
	if not session.is_empty() and session.phase == "playing": return false
	var match_id := registry.get_match_id(peer_id)
	if match_id <= 0 or not models.has(match_id):
		return true
	var model: BattleModel = models[match_id]
	return model.winner != -1

func can_accept_room_request() -> bool:
	return can_create_match()

func can_accept_rematch(model: BattleModel) -> bool:
	return can_create_match() and model.winner != -1

func can_process_request(peer_id: int, now_msec: int = -1) -> bool:
	return admission.can_process_request(peer_id, now_msec)

func register_peer_address(peer_id: int, address: String) -> bool:
	return admission.register_peer_address(peer_id, address)

func release_peer_address(peer_id: int) -> void:
	admission.release_peer_address(peer_id)

func can_create_match() -> bool:
	return accepting_players and not replays.backlog_full()

func match_admission_error() -> String:
	return "서버가 업데이트 준비 중입니다. 잠시 후 다시 시도하세요." if not accepting_players else "서버의 기록 저장이 지연되어 새 전투를 잠시 보류합니다. 잠시 후 다시 시도하세요."

func can_admit_deck(peer_id: int) -> bool:
	# Admission must be checked when the deck arrives, not just on connection.
	return accepting_players and peer_addresses.has(peer_id)

func _remote_address(peer_id: int) -> String:
	var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if enet == null:
		return ""
	var packet_peer := enet.get_peer(peer_id)
	return "" if packet_peer == null else packet_peer.get_remote_address()

func _peer_is_connected(peer_id: int) -> bool:
	if not multiplayer.get_peers().has(peer_id): return false
	if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		var peer: ENetPacketPeer = (multiplayer.multiplayer_peer as ENetMultiplayerPeer).get_peer(peer_id)
		return peer != null and peer.get_state() == ENetPacketPeer.STATE_CONNECTED
	return false

func _disconnect_orphaned_peer(peer_id: int) -> void:
	var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if enet != null and _peer_is_connected(peer_id):
		_disconnect_peer(peer_id)

static func is_safe_command_text(value: String) -> bool:
	return Protocol.is_safe_command_text(value)

static func is_valid_room_code(value: String) -> bool:
	return Protocol.is_valid_room_code(value)

static func is_safe_position(value: float) -> bool:
	return Protocol.is_safe_position(value)

static func is_valid_match_side(side: int) -> bool:
	return Protocol.is_valid_match_side(side)

static func _is_finite_number(value: Variant) -> bool:
	return Protocol._is_finite_number(value)

static func _has_exact_keys(value: Dictionary, expected: Array) -> bool:
	return Protocol._has_exact_keys(value, expected)

static func _number_in_range(value: Variant, minimum: float, maximum: float) -> bool:
	return Protocol._number_in_range(value, minimum, maximum)

static func is_valid_snapshot(data: Dictionary) -> bool:
	return Protocol.is_valid_snapshot(data)

static func _has_required_optional_keys(value: Dictionary, required: Array, optional: Array) -> bool:
	return Protocol._has_required_optional_keys(value, required, optional)

func _process(delta: float) -> void:
	if not server_mode:
		_advance_client_connection(delta)
		_advance_ping(delta)
		return
	_expire_recovery()
	_advance_persistence(delta)
	AccountFlow.advance(self, delta)
	accounts.advance(delta)
	backup_elapsed += delta
	if backup_elapsed >= BACKUP_CHECK_SECONDS:
		backup_elapsed = 0.0
		_backup_state()
	RankedFlow.advance(self)
	TitleFlow.advance(self)
	for waiting_peer in ranked_queue.expire(Time.get_ticks_msec()):
		if _peer_is_connected(int(waiting_peer)):
			receive_quick_status.rpc_id(int(waiting_peer),"timeout"); request_room_list_for(int(waiting_peer))
	for id in join_challenges.keys():
		if Time.get_ticks_msec()>int(join_challenges[id].deadline): join_challenges.erase(id)
	for waiting_peer in quick_queue.expire(Time.get_ticks_msec()):
		if _peer_is_connected(int(waiting_peer)):
			receive_quick_status.rpc_id(int(waiting_peer),"timeout"); request_room_list_for(int(waiting_peer))
	live_refresh_elapsed += delta
	if live_refresh_elapsed >= 5.0:
		live_refresh_elapsed = 0.0
		if not models.is_empty() and not lobby_pages.is_empty():
			lobby_dirty = true # running battles show their elapsed time
	lobby_refresh_elapsed += delta
	if lobby_dirty and lobby_refresh_elapsed >= 0.25:
		lobby_dirty = false
		lobby_refresh_elapsed = 0.0
		var listing := _all_room_listings()
		for peer_id in lobby_pages.keys():
			if registry.has_match(int(peer_id)) or not peer_addresses.has(peer_id):
				lobby_pages.erase(peer_id)
			elif _peer_is_connected(int(peer_id)):
				_send_room_listing(int(peer_id), int(lobby_pages[peer_id]), listing)
	var step := battle.advance(delta, _match_paused)
	_refresh_backlog_status()
	for tick in step.ticks:
		var match_id: int = tick.match_id
		if tick.finished and ranked_matches.has(match_id):
			RankedFlow.settle(self, match_id, models[match_id].winner)
		if tick.finished and meta_matches.has(match_id):
			MetaFlow.on_match_finished(self, match_id)
		if tick.finished and session_matches.has(match_id):
			var code: String = session_matches[match_id]
			if sessions.rooms.has(code) and sessions.rooms[code].phase == "playing":
				sessions.finish(code)
				_push_session(code)
				lobby_dirty = true
		if not tick.events.is_empty():
			_broadcast_combat_events(match_id, tick.events)
	if step.snapshot_due:
		for match_id in models.keys():
			_broadcast_snapshot(int(match_id))

func _exit_tree() -> void:
	if server_mode: accounts.flush() # changes still waiting to be written together

func _advance_client_connection(delta: float) -> void:
	if client_reconnecting:
		var remaining := maxf(0.0,(client_reconnect_deadline-Time.get_ticks_msec())/1000.0)
		reconnect_status.emit(true,remaining)
		if remaining <= 0.0:
			_end_reconnect(); return
		client_phase_elapsed += delta
		if client_phase_elapsed >= CONNECTION_TIMEOUT: _schedule_reconnect()
		return
	if client_connection_state not in ["connecting", "connected", "room_request", "leaving"]:
		return
	client_phase_elapsed += delta
	if client_connection_state == "connecting" and client_phase_elapsed >= CONNECTION_TIMEOUT:
		client_phase_elapsed = 0.0
		if _retry_next_connection_candidate():
			return
		disconnect_from_server()
		connection_status.emit(Localization.text("서버 연결 실패"))
	elif client_connection_state in ["connected", "room_request", "leaving"] and client_phase_elapsed >= ROOM_REQUEST_TIMEOUT:
		if client_room_mode == "session" and client_connection_state == "room_request":
			receive_session_error("방 요청 시간이 초과되었습니다. 다시 시도하세요."); return
		disconnect_from_server()
		connection_status.emit(Localization.text("서버 응답 시간이 초과되었습니다. 다시 시도하세요."))

func _on_peer_connected(peer_id: int) -> void:
	if not server_mode:
		return
	if not accepting_players:
		print("PLAYER_REJECTED_UPDATE peer=%d" % peer_id)
		_disconnect_peer(peer_id)
		return
	if not register_peer_address(peer_id, _remote_address(peer_id)):
		print("PLAYER_REJECTED_INVALID_PEER peer=%d" % peer_id)
		_disconnect_peer(peer_id)
		return
	print("PLAYER_CONNECTED peer=%d" % peer_id)
	# Matching starts only after the authoritative server validates a 3+3 deck.

func _start_paired_match(paired: Dictionary) -> void:
	if paired.size() != 2:
		return
	var peer_id := int(paired.keys()[0])
	var match_id := registry.get_match_id(peer_id)
	var model := BattleModel.new()
	for player_id in paired.keys():
		var deck: Dictionary = peer_decks[int(player_id)]
		model.configure_deck(int(paired[player_id]), deck.units, deck.structures)
	models[match_id] = model
	replays.begin(match_id, model, {"mode": "room"})
	rematch_ready[match_id] = {}
	for player_id in paired.keys():
		match_started.rpc_id(int(player_id), int(paired[player_id]))
	_broadcast_snapshot(match_id)
	print("MATCH_CREATED id=%d players=%s" % [match_id, paired.keys()])

func _generate_room_code() -> String:
	var crypto := Crypto.new()
	for _attempt in 64:
		var random_bytes := crypto.generate_random_bytes(ROOM_CODE_LENGTH)
		if random_bytes.size() != ROOM_CODE_LENGTH:
			return ""
		var code := ""
		for index in ROOM_CODE_LENGTH:
			code += ROOM_CODE_ALPHABET[int(random_bytes[index]) % ROOM_CODE_ALPHABET.length()]
		if not registry.rooms.has(code) and not sessions.rooms.has(code):
			return code
	return ""

func _on_peer_disconnected(peer_id: int) -> void:
	if not server_mode:
		return
	quick_queue.cancel(peer_id)
	ranked_queue.cancel(peer_id)
	cloud_store_times.erase(peer_id)
	AccountFlow.forget_peer(self, peer_id)
	report_counts.erase(peer_id)
	report_window_started.erase(peer_id)
	upload_counts.erase(peer_id)
	var session_peer: bool = sessions.peer_to_room.has(peer_id)
	if session_peer and sessions.suspend(peer_id,Time.get_ticks_msec()+sessions.reconnect_msec(peer_id,int(RECONNECT_GRACE*1000))):
		_push_session(sessions.peer_to_room[peer_id])
		lobby_pages.erase(peer_id); lobby_filters.erase(peer_id); join_challenges.erase(peer_id)
		request_windows.erase(peer_id); release_peer_address(peer_id)
		lobby_dirty = true
		return
	if session_peer: _leave_session(peer_id,true)
	join_challenges.erase(peer_id)
	var match_id := registry.get_match_id(peer_id)
	var players := registry.remove_player(peer_id)
	lobby_pages.erase(peer_id)
	lobby_dirty = true
	for player_id in players:
		if int(player_id) != peer_id and _peer_is_connected(int(player_id)):
			_disconnect_orphaned_peer.call_deferred(int(player_id))
	models.erase(match_id)
	cheated_matches.erase(match_id)
	meta_matches.erase(match_id)
	emote_times.erase(peer_id)
	replays.drop(match_id)
	rematch_ready.erase(match_id)
	peer_decks.erase(peer_id)
	request_windows.erase(peer_id)
	release_peer_address(peer_id)
	print("PLAYER_DISCONNECTED peer=%d" % peer_id)

@rpc("any_peer", "call_remote", "reliable")
func request_submit_deck(unit_deck: Array, structure_deck: Array) -> void:
	if not server_mode:
		return
	var sender := multiplayer.get_remote_sender_id()
	if peer_decks.has(sender) or not can_process_request(sender):
		return
	if not can_admit_deck(sender):
		_disconnect_peer(sender)
		return
	if not validate_deck_payload(unit_deck, structure_deck):
		print("PLAYER_REJECTED_DECK peer=%d" % sender)
		_disconnect_peer(sender)
		return
	peer_decks[sender] = {"units": unit_deck.duplicate(), "structures": structure_deck.duplicate()}
	print("PLAYER_DECK_ACCEPTED peer=%d" % sender)
	receive_deck_accepted.rpc_id(sender)

@rpc("any_peer", "call_remote", "reliable")
func request_create_room(title: String = "") -> void:
	if not server_mode:
		return
	var sender := multiplayer.get_remote_sender_id()
	if sessions.peer_to_room.has(sender): return
	if not can_accept_room_request():
		receive_room_join_failed.rpc_id(sender, match_admission_error())
		return
	if not can_process_request(sender) or not peer_decks.has(sender) or registry.peer_to_room.has(sender) or registry.has_match(sender):
		receive_room_join_failed.rpc_id(sender, Localization.text("지금은 방을 만들 수 없습니다. 잠시 후 다시 시도하세요."))
		return
	if not title.is_empty() and not is_valid_room_name(title):
		receive_room_join_failed.rpc_id(sender, "방 이름은 24자 이내로 입력하세요.")
		return
	var code := _generate_room_code()
	if code.is_empty() or not registry.create_room(sender, code, title.strip_edges()):
		receive_room_join_failed.rpc_id(sender, Localization.text("방을 만들지 못했습니다."))
		return
	lobby_dirty = true
	print("ROOM_CREATED peer=%d" % sender)
	receive_room_created.rpc_id(sender, code)

@rpc("any_peer", "call_remote", "reliable")
func request_join_room(code: String, create_if_missing: bool = false) -> void:
	if not server_mode:
		return
	var sender := multiplayer.get_remote_sender_id()
	if sessions.peer_to_room.has(sender): return
	var normalized := code.strip_edges().to_upper()
	if not can_accept_room_request():
		receive_room_join_failed.rpc_id(sender, match_admission_error())
		return
	if not can_process_request(sender) or not peer_decks.has(sender) or not is_valid_room_code(normalized):
		receive_room_join_failed.rpc_id(sender, Localization.text("올바른 방 코드를 입력하세요."))
		return
	if create_if_missing and allow_test_room_codes and not registry.rooms.has(normalized):
		if registry.create_room(sender, normalized):
			print("ROOM_CREATED peer=%d smoke=true" % sender)
			receive_room_created.rpc_id(sender, normalized)
			return
	var paired := registry.join_room(sender, normalized)
	if paired.is_empty():
		receive_room_join_failed.rpc_id(sender, Localization.text("방을 찾을 수 없거나 이미 시작된 방입니다."))
		return
	print("ROOM_JOINED peer=%d" % sender)
	lobby_dirty = true
	_start_paired_match(paired)

@rpc("any_peer", "call_remote", "reliable")
func request_spawn(kind: String) -> void:
	if not server_mode:
		return
	var sender := multiplayer.get_remote_sender_id()
	if not can_process_request(sender):
		return
	if not is_safe_command_text(kind):
		return
	var match_id := registry.get_match_id(sender)
	if models.has(match_id) and not _match_paused(match_id):
		var side := registry.get_side(sender)
		if models[match_id].unit_decks[side].has(kind) and models[match_id].spawn_unit(side, kind):
			replays.on_spawn(match_id, side, kind)

@rpc("any_peer", "call_remote", "reliable")
func request_place_structure(kind: String, x: float) -> void:
	if not server_mode:
		return
	var sender := multiplayer.get_remote_sender_id()
	if not can_process_request(sender):
		receive_structure_placement_result.rpc_id(sender, false, Localization.text("요청이 너무 빠릅니다."))
		return
	if not is_safe_command_text(kind) or not is_safe_position(x):
		receive_structure_placement_result.rpc_id(sender, false, Localization.text("잘못된 설치 요청입니다."))
		return
	var match_id := registry.get_match_id(sender)
	if not models.has(match_id) or _match_paused(match_id):
		receive_structure_placement_result.rpc_id(sender, false, Localization.text("진행 중인 경기가 없습니다."))
		return
	var side := registry.get_side(sender)
	var model: BattleModel = models[match_id]
	var error := model.structure_placement_error(side, kind, clamp(x, 0.0, BattleModel.WORLD_WIDTH))
	var placed_x: float = clamp(x, 0.0, BattleModel.WORLD_WIDTH)
	var success := error.is_empty() and model.place_structure(side, kind, placed_x)
	if success:
		replays.on_place(match_id, side, kind, placed_x)
	if not success and error.is_empty():
		error = Localization.text("구조물을 설치하지 못했습니다.")
	receive_structure_placement_result.rpc_id(sender, success, error)

## Orders the sender's army to hold at hold line x (kept in its own build zone) or to advance.
@rpc("any_peer", "call_remote", "reliable")
func request_stance(hold: bool, x: float) -> void:
	if not server_mode:
		return
	var sender := multiplayer.get_remote_sender_id()
	if not can_process_request(sender) or not is_safe_position(x):
		return
	var match_id := registry.get_match_id(sender)
	if not models.has(match_id) or _match_paused(match_id):
		return
	var side := registry.get_side(sender)
	var model: BattleModel = models[match_id]
	if model.set_stance(side, hold, x):
		replays.on_stance(match_id, side, hold, float(model.hold_lines[side]))

@rpc("any_peer", "call_remote", "reliable")
func request_rematch() -> void:
	if not server_mode:
		return
	var sender := multiplayer.get_remote_sender_id()
	if sessions.peer_to_room.has(sender): return
	if not can_process_request(sender):
		return
	var match_id := registry.get_match_id(sender)
	if not models.has(match_id):
		return
	if not can_accept_rematch(models[match_id]):
		if not can_create_match():
			receive_room_join_failed.rpc_id(sender, match_admission_error())
		return
	if not rematch_ready.has(match_id):
		rematch_ready[match_id] = {}
	rematch_ready[match_id][sender] = true
	if rematch_ready[match_id].size() >= 2:
		models[match_id].reset()
		replays.begin(match_id, models[match_id], {"mode": "rematch"})
		rematch_ready[match_id] = {}
		_broadcast_snapshot(match_id)

func send_spawn(kind: String) -> void:
	if client_is_spectator: return
	if multiplayer.has_multiplayer_peer():
		request_spawn.rpc_id(1, kind)

func send_structure(kind: String, x: float) -> void:
	if client_is_spectator: return
	if multiplayer.has_multiplayer_peer():
		request_place_structure.rpc_id(1, kind, x)

func send_stance(hold: bool, x: float) -> void:
	if client_is_spectator: return
	if multiplayer.has_multiplayer_peer():
		request_stance.rpc_id(1, hold, x)

func send_rematch() -> void:
	if client_is_spectator: return
	if multiplayer.has_multiplayer_peer():
		request_rematch.rpc_id(1)

@rpc("authority", "call_remote", "reliable")
func receive_deck_accepted() -> void:
	if client_reconnecting:
		request_reconnect.rpc_id(1,client_reconnect_code,client_reconnect_token); return
	if client_room_mode in ["lobby","session"]:
		request_room_list.rpc_id(1,0)
	elif client_room_mode == "join" or client_room_mode == "enter":
		request_join_room.rpc_id(1, client_room_code, client_room_mode == "enter")
	else:
		request_create_room.rpc_id(1)

@rpc("authority", "call_remote", "reliable")
func receive_room_created(code: String) -> void:
	if is_valid_room_code(code):
		client_connection_state = "waiting"
		client_phase_elapsed = 0.0
		room_created.emit(code)

@rpc("authority", "call_remote", "reliable")
func receive_room_join_failed(error: String) -> void:
	if error.length() <= 100:
		if client_room_mode == "lobby" and client_connection_state == "room_request":
			client_connection_state = "lobby"
			client_phase_elapsed = 0.0
		room_join_failed.emit(error)

func _broadcast_snapshot(match_id: int) -> void:
	if not models.has(match_id):
		return
	var data: Dictionary = models[match_id].snapshot()
	data["network"] = _recovery_state(match_id)
	for player_id in _match_audience(match_id):
		if _peer_is_connected(int(player_id)):
			# Each player gets only their own economy; spectators neither side's (Protocol.snapshot_for).
			var view := Protocol.snapshot_for(data, registry.get_side(int(player_id)))
			if int(data.winner)!=-1: receive_completed_snapshot.rpc_id(int(player_id), Protocol.pack(view))
			else: receive_snapshot.rpc_id(int(player_id), Protocol.pack(view))

func _broadcast_combat_events(match_id: int, events: Array) -> void:
	var packed := Protocol.pack(events)
	for player_id in _match_audience(match_id):
		if _peer_is_connected(int(player_id)):
			receive_combat_events.rpc_id(int(player_id), packed)

@rpc("authority", "call_remote", "reliable")
func match_started(side: int) -> void:
	if is_valid_match_side(side):
		client_match_ranked = client_queue_ranked
		client_queue_ranked = false
		client_connection_state = "in_match"
		client_in_match = true
		match_found.emit(side)

@rpc("authority", "call_remote", "unreliable_ordered")
func receive_snapshot(packed: PackedByteArray) -> void:
	_accept_snapshot(Protocol.unpack(packed))

func _accept_snapshot(data: Variant) -> void:
	if data is Dictionary and is_valid_snapshot(data):
		if data.has("network"): recovery_changed.emit(data.network)
		snapshot_received.emit(data)

@rpc("authority", "call_remote", "unreliable_ordered")
func receive_combat_events(packed: PackedByteArray) -> void:
	var events = Protocol.unpack(packed)
	if events is Array and events.size() <= Protocol.MAX_COMBAT_EVENTS:
		combat_events_received.emit(events)

@rpc("authority", "call_remote", "reliable")
func receive_structure_placement_result(success: bool, error: String) -> void:
	if error.length() <= 100:
		structure_placement_result.emit(success, error)

@rpc("authority", "call_remote", "reliable")
func opponent_left() -> void:
	client_in_match = false
	opponent_disconnected.emit()

static func is_valid_room_name(title: String) -> bool:
	return Protocol.is_valid_room_name(title)

func _send_room_listing(peer_id: int, page: int, listing: Array) -> void:
	listing = filtered_listing(listing, String(lobby_filters.get(peer_id, "all")))
	var last_page := maxi(0, (listing.size()-1) / ROOM_LIST_PAGE_SIZE)
	page = clampi(page,0,last_page)
	lobby_pages[peer_id] = page
	receive_room_list.rpc_id(peer_id,{"rooms":listing.slice(page*ROOM_LIST_PAGE_SIZE,(page+1)*ROOM_LIST_PAGE_SIZE),"page":page,"total":listing.size()})

@rpc("any_peer", "call_remote", "reliable")
func request_room_list(page: int = 0) -> void:
	if not server_mode: return
	var sender := multiplayer.get_remote_sender_id()
	if not can_process_request(sender) or not peer_decks.has(sender) or registry.has_match(sender): return
	_send_room_listing(sender,maxi(0,page),_all_room_listings())

@rpc("any_peer", "call_remote", "reliable")
func request_leave_room() -> void:
	if not server_mode: return
	var sender := multiplayer.get_remote_sender_id()
	if sessions.peer_to_room.has(sender): return
	if not can_process_request(sender) or not peer_decks.has(sender) or registry.has_match(sender): return
	registry.remove_player(sender)
	lobby_dirty = true
	_send_room_listing(sender,0,_all_room_listings())

static func is_valid_room_listing(data: Dictionary) -> bool:
	return Protocol.is_valid_room_listing(data)

@rpc("authority", "call_remote", "reliable")
func receive_room_list(data: Dictionary) -> void:
	if not is_valid_room_listing(data) or client_connection_state in ["idle","in_match"]: return
	if client_connection_state in ["connected","leaving"]:
		client_connection_state = "lobby"
		client_phase_elapsed = 0.0
	room_list_received.emit(data)

## Picks which rooms the lobby list shows ("all", "waiting" or "live"); the server answers with page one.
func set_room_filter(filter: String) -> void:
	if client_connection_state == "lobby" and filter in ROOM_FILTERS:
		request_room_filter.rpc_id(1, filter)

@rpc("any_peer", "call_remote", "reliable")
func request_room_filter(filter: String) -> void:
	if not server_mode: return
	var sender := multiplayer.get_remote_sender_id()
	if not can_process_request(sender) or not peer_decks.has(sender) or registry.has_match(sender) or not filter in ROOM_FILTERS: return
	lobby_filters[sender] = filter
	_send_room_listing(sender, 0, _all_room_listings())

func browse_rooms(page: int = 0) -> void:
	if client_connection_state == "lobby": request_room_list.rpc_id(1,page)

func create_lobby_room(title: String) -> bool:
	if client_connection_state != "lobby" or not is_valid_room_name(title): return false
	client_room_name = title.strip_edges()
	client_connection_state = "room_request"
	client_phase_elapsed = 0.0
	request_create_room.rpc_id(1,client_room_name)
	return true

func join_lobby_room(code: String) -> bool:
	if client_connection_state != "lobby" or not is_valid_room_code(code): return false
	client_connection_state = "room_request"
	client_phase_elapsed = 0.0
	request_join_room.rpc_id(1,code,false)
	return true

func leave_lobby_room() -> void:
	if client_connection_state != "waiting": return
	client_connection_state = "leaving"
	client_phase_elapsed = 0.0
	request_leave_room.rpc_id(1)

func _all_room_listings() -> Array:
	var rooms := sessions.listing()
	for entry in rooms:
		if entry.state == "playing" and not entry.locked:
			var live := _live_info(String(entry.code))
			if not live.is_empty():
				entry["live"] = live
	return rooms + registry.room_listing()

## Names, decks and elapsed time of a running battle; private (locked) rooms never get this.
func _live_info(code: String) -> Dictionary:
	var room: Dictionary = sessions.rooms.get(code, {})
	var match_id := int(room.get("match_id", 0))
	var ids: Array = registry.matches.get(match_id, [])
	if room.is_empty() or not models.has(match_id) or ids.size() != 2:
		return {}
	var names: Array = []
	for id in ids:
		if not room.members.has(id):
			return {}
		names.append(String(room.members[id].nickname))
	var model: BattleModel = models[match_id]
	return {"names": names, "elapsed": snappedf(model.elapsed, 0.1), "units": [model.unit_decks[0].duplicate(), model.unit_decks[1].duplicate()]}

## "all", "waiting" (open to join) or "live" (battle in progress, most watched first).
static func filtered_listing(listing: Array, filter: String) -> Array:
	if filter == "waiting":
		return listing.filter(func(entry): return String(entry.get("state", "waiting")) == "waiting")
	if filter == "live":
		var live: Array = listing.filter(func(entry): return String(entry.get("state", "")) == "playing")
		live.sort_custom(func(a, b): return int(a.get("spectators", 0)) > int(b.get("spectators", 0)))
		return live
	return listing

func _match_audience(match_id: int) -> Array:
	if session_matches.has(match_id):
		var room: Dictionary = sessions.rooms.get(session_matches[match_id],{})
		if not room.is_empty(): return room.members.keys()
	return registry.matches.get(match_id,[])

func _push_session(code: String) -> void:
	SessionFlow._push_session(self, code)

func _cleanup_session_match(match_id: int) -> void:
	SessionFlow._cleanup_session_match(self, match_id)

func _leave_session(peer_id: int, disconnected: bool = false, preserve_result: bool = false) -> void:
	SessionFlow._leave_session(self, peer_id, disconnected, preserve_result)

static func _hex_string(value: String, length: int) -> bool:
	return Protocol._hex_string(value, length)

func _can_enter_session(peer_id: int) -> bool:
	return SessionFlow._can_enter_session(self, peer_id)

@rpc("any_peer", "call_remote", "reliable")
func request_create_session(title: String, nickname: String, salt: String, secret: String) -> void:
	SessionFlow.request_create_session(self, title, nickname, salt, secret)

@rpc("any_peer", "call_remote", "reliable")
func request_session_challenge(code: String, nickname: String, role: String) -> void:
	SessionFlow.request_session_challenge(self, code, nickname, role)

@rpc("any_peer", "call_remote", "reliable")
func request_join_session(response: String) -> void:
	SessionFlow.request_join_session(self, response)

@rpc("any_peer", "call_remote", "reliable")
func request_session_ready(ready: bool) -> void:
	SessionFlow.request_session_ready(self, ready)

@rpc("any_peer", "call_remote", "reliable")
func request_session_deck(units: Array, structures: Array) -> void:
	SessionFlow.request_session_deck(self, units, structures)

@rpc("any_peer", "call_remote", "reliable")
func request_session_start() -> void:
	SessionFlow.request_session_start(self)

func _begin_session_match(owner_id: int, mode: String) -> void:
	SessionFlow._begin_session_match(self, owner_id, mode)

@rpc("any_peer", "call_remote", "reliable")
func request_quick_match(nickname: String) -> void:
	SessionFlow.request_quick_match(self, nickname)

@rpc("any_peer", "call_remote", "reliable")
func request_cancel_quick_match() -> void:
	SessionFlow.request_cancel_quick_match(self)

func request_room_list_for(peer_id: int) -> void:
	SessionFlow.request_room_list_for(self, peer_id)

## Turns every waiting pair into a started session match (both players start ready).
func _pair_quick_queue() -> void:
	SessionFlow._pair_quick_queue(self)

@rpc("any_peer", "call_remote", "reliable")
func request_session_return() -> void:
	SessionFlow.request_session_return(self)

@rpc("any_peer", "call_remote", "reliable")
func request_session_leave() -> void:
	SessionFlow.request_session_leave(self)

static func valid_session_state(data: Dictionary) -> bool:
	return Protocol.valid_session_state(data)

@rpc("authority", "call_remote", "reliable")
func receive_session_state(data: Dictionary) -> void:
	ClientSessionFlow.receive_session_state(self, data)

@rpc("authority", "call_remote", "reliable")
func receive_session_challenge(code: String, salt: String, nonce: String) -> void:
	ClientSessionFlow.receive_session_challenge(self, code, salt, nonce)

@rpc("authority", "call_remote", "reliable")
func receive_session_error(text: String) -> void:
	ClientSessionFlow.receive_session_error(self, text)

@rpc("authority", "call_remote", "reliable")
func receive_session_closed(text: String) -> void:
	ClientSessionFlow.receive_session_closed(self, text)

@rpc("authority", "call_remote", "reliable")
func session_spectate() -> void:
	ClientSessionFlow.session_spectate(self)

func create_session_room(title: String, password: String = "") -> bool:
	return ClientSessionFlow.create_session_room(self, title, password)

func start_quick_match() -> bool:
	return ClientSessionFlow.start_quick_match(self)

func cancel_quick_match() -> bool:
	return ClientSessionFlow.cancel_quick_match(self)

@rpc("authority", "call_remote", "reliable")
func receive_quick_status(state: String) -> void:
	ClientSessionFlow.receive_quick_status(self, state)

func join_session_room(code: String, password: String = "", spectator: bool = false) -> bool:
	return ClientSessionFlow.join_session_room(self, code, password, spectator)

func _match_paused(match_id: int) -> bool:
	return session_matches.has(match_id) and sessions.paused(String(session_matches[match_id]))

func _recovery_state(match_id: int) -> Dictionary:
	var remaining := 0.0
	if session_matches.has(match_id):
		var room: Dictionary = sessions.rooms.get(session_matches[match_id],{})
		if not room.is_empty() and room.phase == "playing":
			for id in sessions.players(room):
				var member: Dictionary = room.members[id]
				if not member.connected: remaining = maxf(remaining,maxf(0.0,(int(member.reconnect_deadline)-Time.get_ticks_msec())/1000.0))
	return {"paused":_match_paused(match_id),"reconnect_remaining":remaining}

static func valid_recovery_state(data: Variant) -> bool:
	return Protocol.valid_recovery_state(data)

func _finish_match(match_id: int, winner: int) -> void:
	if not models.has(match_id) or models[match_id].winner != -1: return
	models[match_id].winner = winner
	replays.settle(match_id, models[match_id])
	RankedFlow.settle(self, match_id, winner)
	MetaFlow.on_match_finished(self, match_id)
	if session_matches.has(match_id):
		sessions.finish(String(session_matches[match_id])); _push_session(String(session_matches[match_id]))
	_broadcast_snapshot(match_id); lobby_dirty = true

func send_surrender() -> bool:
	if client_is_spectator or not client_in_match or client_reconnecting: return false
	request_surrender.rpc_id(1)
	return true

@rpc("any_peer", "call_remote", "reliable")
func request_surrender() -> void:
	if not server_mode: return
	var sender := multiplayer.get_remote_sender_id()
	if not can_process_request(sender): return
	var mid := registry.get_match_id(sender)
	var side := registry.get_side(sender)
	if not is_valid_match_side(side) or not models.has(mid): return
	_finish_match(mid,1-side)

func _issue_reconnect(peer_id: int) -> void:
	ReconnectFlow._issue_reconnect(self, peer_id)

@rpc("authority", "call_remote", "reliable")
func receive_reconnect_credentials(code: String, token: String) -> void:
	if client_connection_state == "idle" or not is_valid_room_code(code) or not _hex_string(token,64): return
	client_reconnect_code = code; client_reconnect_token = token

@rpc("any_peer", "call_remote", "reliable")
func request_reconnect(code: String, token: String) -> void:
	ReconnectFlow.request_reconnect(self, code, token)

@rpc("authority", "call_remote", "reliable")
func receive_reconnect_result(success: bool) -> void:
	if not client_reconnecting: return
	if not success: _end_reconnect(); return
	client_reconnecting = false; client_phase_elapsed = 0.0
	reconnect_status.emit(false,0.0)

func _schedule_reconnect() -> void:
	if not client_reconnecting: return
	client_connection_generation += 1
	client_connection_state = "recovering"; client_phase_elapsed = 0.0
	_retry_reconnect_after_delay.call_deferred(client_connection_generation)

var _reconnect_retry_delay := 0.5

func _retry_reconnect_after_delay(generation: int) -> void:
	await get_tree().create_timer(_reconnect_retry_delay).timeout
	if generation != client_connection_generation or not client_reconnecting: return
	if Time.get_ticks_msec() >= client_reconnect_deadline or client_connection_candidates.is_empty():
		_end_reconnect(); return
	client_connection_index = (client_connection_index+1)%client_connection_candidates.size()
	_start_client_attempt(String(client_connection_candidates[client_connection_index]))

func _end_reconnect() -> void:
	disconnect_from_server()
	reconnect_status.emit(false,0.0)
	connection_status.emit("재접속 시간이 초과되었습니다.")
	opponent_disconnected.emit()

func _expire_recovery() -> void:
	ReconnectFlow._expire_recovery(self)

func _advance_ping(delta: float) -> void:
	if client_connection_state in ["idle","connecting","recovering"] or client_reconnecting: return
	ping_elapsed += delta
	if ping_elapsed < 2.0: return
	ping_elapsed = 0.0
	ping_sequence = (ping_sequence+1)%2147483647
	pending_ping = {"sequence":ping_sequence,"sent":Time.get_ticks_msec()}
	request_ping.rpc_id(1,ping_sequence)

@rpc("any_peer", "call_remote", "unreliable")
func request_ping(sequence: int) -> void:
	if not server_mode: return
	var sender := multiplayer.get_remote_sender_id()
	if sequence < 0 or not peer_addresses.has(sender) or not can_process_request(sender): return
	receive_pong.rpc_id(sender,sequence)

@rpc("authority", "call_remote", "unreliable")
func receive_pong(sequence: int) -> void:
	if pending_ping.is_empty() or int(pending_ping.sequence) != sequence: return
	client_latency_ms = maxi(0,Time.get_ticks_msec()-int(pending_ping.sent))
	pending_ping.clear(); latency_updated.emit(client_latency_ms)

@rpc("any_peer", "call_remote", "reliable")
func request_lobby_deck(units: Array, structures: Array) -> void:
	if not server_mode: return
	var sender := multiplayer.get_remote_sender_id()
	if not can_process_request(sender) or not _can_enter_session(sender) or not validate_deck_payload(units,structures): return
	peer_decks[sender] = {"units":units.duplicate(),"structures":structures.duplicate()}

func _disconnect_peer(peer_id: int) -> void:
	# Administrative closes do not emit SceneMultiplayer.peer_disconnected.
	# Leave explicitly (no reconnect grace), then clean authoritative indexes.
	if sessions.peer_to_room.has(peer_id): _leave_session(peer_id,true)
	multiplayer.disconnect_peer(peer_id)
	_on_peer_disconnected(peer_id)

@rpc("authority", "call_remote", "reliable")
func receive_completed_snapshot(packed: PackedByteArray) -> void:
	# Final per-kind reports exceed a single datagram; ENet reliable fragmentation
	# avoids sending the only result/report over an oversized unreliable packet.
	_accept_snapshot(Protocol.unpack(packed))

# ---------- Community statistics and the daily board ----------

func _advance_persistence(delta: float) -> void:
	persistence_elapsed += delta
	if persistence_elapsed >= PERSISTENCE_RETRY_SECONDS:
		persistence_elapsed = 0.0
		flush_persistence()

func flush_persistence() -> void:
	replays.retry_pending()
	if BattleReplay.list_saved(false).size() > BattleReplay.MAX_SAVED:
		BattleReplay._prune()
	shelf._trim()
	stats.flush(true)
	daily_board.flush()
	accounts.flush()
	ranked_stats.flush()
	_refresh_backlog_status()
	if server_mode and can_create_match():
		_pair_quick_queue()

func _refresh_backlog_status() -> void:
	var blocked := replays.backlog_full()
	if blocked == replay_backlog_blocked:
		return
	replay_backlog_blocked = blocked
	print("REPLAY_BACKLOG blocked=%s pending=%d commands=%d" % [blocked, replays.pending.size(), replays.pending_command_count()])

## Memory-only stores need no disk write. Finished replay archives always do.
func pending_persistence_count() -> int:
	return replays.pending.size() + int(not stats.path.is_empty() and stats.dirty) + int(not daily_board.path.is_empty() and daily_board.dirty) + int(not accounts.path.is_empty() and accounts.dirty) + int(not ranked_stats.path.is_empty() and ranked_stats.dirty)

func configure_stats(directory: String) -> void:
	stats.configure(directory)
	daily_board.configure(directory)
	shelf.configure(directory)
	replays.stats = stats

## `fetch_keys` false keeps tests offline; they load signing keys into `google` themselves.
func configure_accounts(directory: String, fetch_keys: bool = true) -> void:
	state_dir = directory
	_backup_state() # before anything is written, so today's copy holds yesterday's data
	AccountFlow.configure(self, directory, fetch_keys)
	cloud.configure(directory)
	reports.configure(directory)
	ranked_stats.configure(directory, accounts.current_season())

func _backup_state() -> void:
	if not state_dir.is_empty():
		var now := int(Time.get_unix_time_from_system())
		ServerBackup.snapshot(state_dir, now)
		reports.prune(now)
		# Accounts whose deletion grace ended go for good, with their cloud saves.
		for id in accounts.purge_withdrawn():
			cloud.delete(String(id))
		accounts.award_seasons() # a server that runs through the turn of the month hands them out too
		accounts.flush()

# ---------- Accounts (Google sign-in) ----------

signal account_nonce_received(nonce: String)
## The desktop OAuth client the server offers for PC sign-in ("" when it does not).
signal account_desktop_client_received(client_id: String)
## Server: stands in for Google's token endpoint in tests (code, verifier, redirect) -> ID token.
var desktop_exchange_override := Callable()
var desktop_exchanges := 0
signal account_result_received(result: Dictionary)

## Credentials (Google tokens, session tokens) go only to a server whose certificate was verified.
func account_ready() -> bool:
	return client_is_online() and client_transport_verified

func account_request_nonce() -> bool:
	if not account_ready(): return false
	request_account_nonce.rpc_id(1)
	return true

func account_sign_in(google_token: String) -> bool:
	if not account_ready(): return false
	request_account_login.rpc_id(1, google_token)
	return true

func account_desktop_login(code: String, verifier: String, redirect_uri: String) -> bool:
	if not account_ready(): return false
	request_account_desktop_login.rpc_id(1, code, verifier, redirect_uri)
	return true

func account_create(nickname: String) -> bool:
	if not account_ready(): return false
	request_account_create.rpc_id(1, nickname)
	return true

func account_resume(session: String) -> bool:
	if not account_ready(): return false
	request_account_resume.rpc_id(1, session)
	return true

func account_rename(nickname: String) -> bool:
	if not account_ready(): return false
	request_account_rename.rpc_id(1, nickname)
	return true

func account_delete() -> bool:
	if not account_ready(): return false
	request_account_delete.rpc_id(1)
	return true

func account_sign_out(session: String) -> bool:
	if not account_ready(): return false
	request_account_logout.rpc_id(1, session)
	return true

@rpc("any_peer", "call_remote", "reliable")
func request_account_nonce() -> void:
	AccountFlow.request_nonce(self)

@rpc("any_peer", "call_remote", "reliable")
func request_account_login(google_token: String) -> void:
	AccountFlow.request_login(self, google_token)

@rpc("any_peer", "call_remote", "reliable")
func request_account_desktop_login(code: String, verifier: String, redirect_uri: String) -> void:
	AccountFlow.request_desktop_login(self, code, verifier, redirect_uri)

@rpc("any_peer", "call_remote", "reliable")
func request_account_create(nickname: String) -> void:
	AccountFlow.request_create(self, nickname)

@rpc("any_peer", "call_remote", "reliable")
func request_account_resume(session: String) -> void:
	AccountFlow.request_resume(self, session)

@rpc("any_peer", "call_remote", "reliable")
func request_account_rename(nickname: String) -> void:
	AccountFlow.request_rename(self, nickname)

@rpc("any_peer", "call_remote", "reliable")
func request_account_delete() -> void:
	AccountFlow.request_delete(self)

@rpc("any_peer", "call_remote", "reliable")
func request_account_logout(session: String) -> void:
	AccountFlow.request_logout(self, session)

@rpc("authority", "call_remote", "reliable")
func receive_account_nonce(nonce: String) -> void:
	if nonce.length() == 32:
		account_nonce_received.emit(nonce)

@rpc("authority", "call_remote", "reliable")
func receive_account_desktop_client(client_id: String) -> void:
	if client_id.is_empty() or (client_id.length() <= 128 and client_id.ends_with(".apps.googleusercontent.com")):
		account_desktop_client_received.emit(client_id)

@rpc("authority", "call_remote", "reliable")
func receive_account_result(result: Dictionary) -> void:
	if AccountFlow.valid_result(result):
		account_result_received.emit(result)

# ---------- Ranked games, reports and cloud saves (signed-in accounts) ----------

signal ranked_profile_received(data: Dictionary)
signal ban_phase_started(data: Dictionary)
signal ranked_result_received(data: Dictionary)
signal report_result_received(error: String)
signal cloud_save_received(revision: int, text: String)
signal cloud_save_stored(ok: bool, revision: int, error: String)

## Whether the queue the client waits in is the ranked one, and whether the current match came from it.
var client_queue_ranked := false
var client_match_ranked := false

func start_ranked_match() -> bool:
	if not account_ready() or client_connection_state != "lobby": return false
	client_connection_state = "queued"; client_phase_elapsed = 0.0
	client_queue_ranked = true
	request_ranked_match.rpc_id(1)
	return true

func cancel_ranked_match() -> bool:
	if client_connection_state != "queued" or not client_queue_ranked: return false
	request_cancel_ranked_match.rpc_id(1)
	return true

func send_ranked_profile_request() -> bool:
	if not client_is_online(): return false
	request_ranked_profile.rpc_id(1)
	return true

func send_ban(kind: String) -> bool:
	if not client_is_online(): return false
	request_ban.rpc_id(1, kind)
	return true

func send_report(reason: String) -> bool:
	if not account_ready() or reason not in ReportLog.REASONS: return false
	request_report.rpc_id(1, reason)
	return true

func send_cloud_load() -> bool:
	if not account_ready(): return false
	request_cloud_load.rpc_id(1)
	return true

func send_cloud_store(expected: int, text: String) -> bool:
	if not account_ready() or text.length() > CloudFlow.MAX_CHARS: return false
	request_cloud_store.rpc_id(1, expected, text)
	return true

@rpc("any_peer", "call_remote", "reliable")
func request_ranked_match() -> void:
	RankedFlow.request_match(self)

@rpc("any_peer", "call_remote", "reliable")
func request_cancel_ranked_match() -> void:
	RankedFlow.request_cancel(self)

@rpc("any_peer", "call_remote", "reliable")
func request_ban(kind: String) -> void:
	RankedFlow.request_ban(self, kind)

@rpc("authority", "call_remote", "reliable")
func receive_ban_phase(data: Dictionary) -> void:
	if RankedFlow.valid_ban_phase(data):
		ban_phase_started.emit(data)

@rpc("any_peer", "call_remote", "reliable")
func request_ranked_profile() -> void:
	RankedFlow.request_profile(self)

@rpc("any_peer", "call_remote", "reliable")
func request_report(reason: String) -> void:
	RankedFlow.request_report(self, reason)

@rpc("any_peer", "call_remote", "reliable")
func request_cloud_load() -> void:
	CloudFlow.request_load(self)

@rpc("any_peer", "call_remote", "reliable")
func request_cloud_store(expected: int, text: String) -> void:
	CloudFlow.request_store(self, expected, text)

@rpc("authority", "call_remote", "reliable")
func receive_ranked_profile(data: Dictionary) -> void:
	if RankedFlow.valid_profile(data):
		ranked_profile_received.emit(data)

@rpc("authority", "call_remote", "reliable")
func receive_ranked_result(data: Dictionary) -> void:
	if RankedFlow.valid_result(data):
		ranked_result_received.emit(data)

@rpc("authority", "call_remote", "reliable")
func receive_report_result(error: String) -> void:
	if error.length() <= 32:
		report_result_received.emit(error)

@rpc("authority", "call_remote", "reliable")
func receive_cloud_save(revision: int, text: String) -> void:
	if CloudFlow.valid_load(revision, text):
		cloud_save_received.emit(revision, text)

@rpc("authority", "call_remote", "reliable")
func receive_cloud_stored(ok: bool, revision: int, error: String) -> void:
	if CloudFlow.valid_stored(ok, revision, error):
		cloud_save_stored.emit(ok, revision, error)

# ---------- Titles and roles (signed-in accounts) ----------

signal title_state_received(data: Dictionary)

func send_title_state_request() -> bool:
	if not account_ready(): return false
	request_title_state.rpc_id(1)
	return true

func send_wear_title(title: String) -> bool:
	if not account_ready(): return false
	request_wear_title.rpc_id(1, title)
	return true

func send_appoint(nickname: String, enabled: bool) -> bool:
	if not account_ready(): return false
	request_appoint.rpc_id(1, nickname, enabled)
	return true

func send_cheat_titles() -> bool:
	if not account_ready(): return false
	request_cheat_titles.rpc_id(1)
	return true

## Sends an offline feat (campaign / daily / endless command log, as JSON) for the server to verify.
func send_title_verify(kind: String, text: String) -> bool:
	if not account_ready() or text.length() > TitleFlow.TitleVerifier.MAX_TEXT: return false
	request_title_verify.rpc_id(1, kind, text)
	return true

## A cheat in the current online match (super and hyper accounts only; the server checks).
func send_cheat(action: String) -> bool:
	if not account_ready() or not Cheats.valid(action): return false
	request_cheat.rpc_id(1, action)
	return true

@rpc("any_peer", "call_remote", "reliable")
func request_cheat(action: String) -> void:
	if not server_mode: return
	var sender := multiplayer.get_remote_sender_id()
	if not can_process_request(sender) or not Cheats.valid(action) or action in Cheats.SOLO_ONLY: return
	var account := String(peer_accounts.get(sender, ""))
	if account.is_empty() or not TitleFlow.Titles.can_cheat(accounts.role_of(account)): return
	var match_id := registry.get_match_id(sender)
	var side := registry.get_side(sender)
	if not models.has(match_id) or side < 0 or side > 1 or not Cheats.perform(models[match_id], side, action): return
	print("CHEAT_USED match=%d action=%s" % [match_id, action])
	if not cheated_matches.has(match_id):
		cheated_matches[match_id] = true
		replays.drop(match_id) # a cheat is not a command: the log could not replay this battle
		for peer in registry.get_players_for_peer(sender):
			if int(peer) != sender and _peer_is_connected(int(peer)):
				receive_session_error.rpc_id(int(peer), Localization.text("이 판은 랭크 점수에 반영되지 않습니다."))

@rpc("any_peer", "call_remote", "reliable")
func request_title_state() -> void:
	TitleFlow.request_state(self)

@rpc("any_peer", "call_remote", "reliable")
func request_wear_title(title: String) -> void:
	TitleFlow.request_wear(self, title)

@rpc("any_peer", "call_remote", "reliable")
func request_appoint(nickname: String, enabled: bool) -> void:
	TitleFlow.request_appoint(self, nickname, enabled)

@rpc("any_peer", "call_remote", "reliable")
func request_cheat_titles() -> void:
	TitleFlow.request_cheat_titles(self)

@rpc("any_peer", "call_remote", "reliable")
func request_title_verify(kind: String, text: String) -> void:
	TitleFlow.request_verify(self, kind, text)

@rpc("authority", "call_remote", "reliable")
func receive_title_state(data: Dictionary) -> void:
	if TitleFlow.valid_state(data):
		title_state_received.emit(data)

# ---------- Progression: gold, quests, pass, shop, cosmetics, profile cards, emotes ----------

signal meta_state_received(data: Dictionary)
signal profile_card_received(card: Dictionary)
signal match_looks_received(looks: Array)
signal emote_received(side: int, emote: String)

func send_meta_request() -> bool:
	if not account_ready(): return false
	request_meta.rpc_id(1)
	return true

func send_buy(item: String) -> bool:
	if not account_ready(): return false
	request_buy.rpc_id(1, item)
	return true

func send_equip(item: String, index: int) -> bool:
	if not account_ready(): return false
	request_equip.rpc_id(1, item, index)
	return true

func send_profile_card_request(nickname: String) -> bool:
	if not client_is_online(): return false
	request_profile_card.rpc_id(1, nickname)
	return true

func send_emote(emote: String) -> bool:
	if not client_in_match or client_is_spectator or not client_is_online(): return false
	request_emote.rpc_id(1, emote)
	return true

@rpc("any_peer", "call_remote", "reliable")
func request_meta() -> void:
	MetaFlow.request_state(self)

@rpc("any_peer", "call_remote", "reliable")
func request_buy(item: String) -> void:
	MetaFlow.request_buy(self, item)

@rpc("any_peer", "call_remote", "reliable")
func request_equip(item: String, index: int) -> void:
	MetaFlow.request_equip(self, item, index)

@rpc("any_peer", "call_remote", "reliable")
func request_profile_card(nickname: String) -> void:
	MetaFlow.request_profile_card(self, nickname)

@rpc("any_peer", "call_remote", "reliable")
func request_emote(emote: String) -> void:
	MetaFlow.request_emote(self, emote)

@rpc("authority", "call_remote", "reliable")
func receive_meta_state(data: Dictionary) -> void:
	if MetaFlow.valid_state(data):
		meta_state_received.emit(data)

@rpc("authority", "call_remote", "reliable")
func receive_profile_card(card: Dictionary) -> void:
	if MetaFlow.valid_card(card):
		profile_card_received.emit(card)

@rpc("authority", "call_remote", "reliable")
func receive_match_looks(looks: Array) -> void:
	if MetaFlow.valid_looks(looks):
		match_looks_received.emit(looks)

@rpc("authority", "call_remote", "reliable")
func receive_emote(side: int, emote: String) -> void:
	if (side == 0 or side == 1) and MetaFlow.Progression.valid_cosmetic(emote) and String(MetaFlow.Progression.cosmetic(emote).slot) == "emote":
		emote_received.emit(side, emote)

func client_is_online() -> bool:
	return not (client_connection_state in ["idle", "connecting", "recovering"]) and not client_reconnecting

func send_stats_request(decks: Array) -> void:
	if client_is_online():
		request_meta_stats.rpc_id(1, decks.slice(0, ServerStats.MAX_LOOKUP))

@rpc("any_peer", "call_remote", "reliable")
func request_meta_stats(decks: Array) -> void:
	if not server_mode: return
	var sender := multiplayer.get_remote_sender_id()
	if not can_process_request(sender): return
	var clean: Array = []
	for deck in decks.slice(0, ServerStats.MAX_LOOKUP):
		if deck is Array and deck.size() == BattleModel.DECK_SIZE and deck.all(func(kind): return kind is String and BattleModel.UNIT_STATS.has(kind)):
			clean.append(deck)
	receive_meta_stats.rpc_id(sender, stats.snapshot(clean))

@rpc("authority", "call_remote", "reliable")
func receive_meta_stats(data: Dictionary) -> void:
	if not MetaStats.valid_snapshot(data) or String(data.ruleset) != ServerStats.ruleset_id(): return
	MetaStats.store(data)
	meta_stats_received.emit(MetaStats.current())

func send_result_report(units: Array, structures: Array, result: int, mode: String) -> void:
	if client_is_online():
		report_result.rpc_id(1, units, structures, result, mode, ServerStats.ruleset_id())

func send_confirmed_report(id: String, sequence: int, units: Array, structures: Array, result: int, mode: String, ruleset: String) -> void:
	if client_is_online():
		request_confirmed_report.rpc_id(1, id, sequence, units, structures, result, mode, ruleset)

## A long-lived connection can keep reporting, while bursts remain bounded.
func _report_window_full(sender: int) -> bool:
	var now := Time.get_ticks_msec()
	if not report_window_started.has(sender) or now - int(report_window_started[sender]) >= REPORT_WINDOW_MSEC:
		report_window_started[sender] = now
		report_counts[sender] = 0
	return int(report_counts.get(sender, 0)) >= MAX_REPORTS_PER_WINDOW

@rpc("any_peer", "call_remote", "reliable")
func request_confirmed_report(id: String, sequence: int, units: Array, structures: Array, result: int, mode: String, ruleset: String) -> void:
	if not server_mode: return
	var sender := multiplayer.get_remote_sender_id()
	if not can_process_request(sender) or ruleset != stats.ruleset or not MetaStats.REPORT_MODES.has(mode) or not ServerStats.valid_report_id(id) or sequence <= 0 or sequence >= ServerStats.MAX_COUNT:
		return
	var is_new := sequence > int(stats.report_sequences.get(id, 0))
	var full := _report_window_full(sender)
	if is_new and full:
		return
	var previous := int(stats.data.reported.matches)
	var saved := stats.record_report(id, sequence, units, structures, result)
	if int(stats.data.reported.matches) > previous:
		report_counts[sender] = int(report_counts.get(sender, 0)) + 1
	if saved:
		receive_result_report_saved.rpc_id(sender, id, sequence)

@rpc("authority", "call_remote", "reliable")
func receive_result_report_saved(id: String, sequence: int) -> void:
	result_report_saved.emit(id, sequence)

## Results the client reports about its own solo battles. Trusted as sent for now; they are counted
## in a separate "reported" bucket so they can be audited or discarded later.
@rpc("any_peer", "call_remote", "reliable")
func report_result(units: Array, structures: Array, result: int, mode: String, ruleset: String) -> void:
	if not server_mode: return
	var sender := multiplayer.get_remote_sender_id()
	if not can_process_request(sender) or ruleset != stats.ruleset or not MetaStats.REPORT_MODES.has(mode): return
	if _report_window_full(sender): return
	if stats.record("reported", units, structures, result):
		report_counts[sender] = int(report_counts.get(sender, 0)) + 1
		stats.flush()

func send_daily_score(date: String, install_id: String, nickname: String, score: int, seconds: float, ruleset: String = "") -> void:
	if client_is_online():
		submit_daily_score.rpc_id(1, date, install_id, nickname, score, seconds, ServerStats.ruleset_id() if ruleset.is_empty() else ruleset)

func send_daily_board_request(date: String, install_id: String) -> void:
	if client_is_online():
		request_daily_board.rpc_id(1, date, install_id, ServerStats.ruleset_id())

@rpc("any_peer", "call_remote", "reliable")
func submit_daily_score(date: String, install_id: String, nickname: String, score: int, seconds: float, ruleset: String) -> void:
	if not server_mode: return
	var sender := multiplayer.get_remote_sender_id()
	if not can_process_request(sender) or ruleset != daily_board.ruleset: return
	if daily_board.submit(date, install_id, nickname, score, seconds):
		receive_daily_board.rpc_id(sender, daily_board.board(date, install_id))
		if daily_board.path.is_empty() or not daily_board.dirty:
			receive_daily_score_saved.rpc_id(sender, install_id, date, score, seconds, ruleset)

@rpc("authority", "call_remote", "reliable")
func receive_daily_score_saved(id: String, date: String, score: int, seconds: float, ruleset: String) -> void:
	if ruleset == ServerStats.ruleset_id():
		daily_score_saved.emit(id, date, score, seconds, ruleset)

@rpc("any_peer", "call_remote", "reliable")
func request_daily_board(date: String, install_id: String, ruleset: String) -> void:
	if not server_mode: return
	var sender := multiplayer.get_remote_sender_id()
	if not can_process_request(sender) or ruleset != daily_board.ruleset or not ServerDailyBoard.accepts_date(date, DailyChallenge.date_key()): return
	receive_daily_board.rpc_id(sender, daily_board.board(date, install_id))

@rpc("authority", "call_remote", "reliable")
func receive_daily_board(data: Dictionary) -> void:
	if not MetaStats.valid_board(data) or String(data.ruleset) != ServerStats.ruleset_id(): return
	MetaStats.boards[String(data.date)] = data
	daily_board_received.emit(data)

# ---------- Replay codes and recent online battles ----------

func send_replay_upload(text: String) -> void:
	if client_is_online():
		upload_replay.rpc_id(1, text)

func send_replay_fetch(code: String) -> void:
	if client_is_online():
		fetch_replay.rpc_id(1, code)

func send_recent_request() -> void:
	if client_is_online():
		request_recent_replays.rpc_id(1)

## Shares a replay by code. Answers with the code, or "" when the text was refused.
@rpc("any_peer", "call_remote", "reliable")
func upload_replay(text: String) -> void:
	if not server_mode: return
	var sender := multiplayer.get_remote_sender_id()
	if not can_process_request(sender): return
	var code := ""
	if text.length() <= ServerReplayShelf.MAX_TEXT and int(upload_counts.get(sender, 0)) < MAX_UPLOADS_PER_CONNECTION:
		upload_counts[sender] = int(upload_counts.get(sender, 0)) + 1
		code = shelf.add(text, false)
	receive_replay_code.rpc_id(sender, code)

@rpc("any_peer", "call_remote", "reliable")
func fetch_replay(code: String) -> void:
	if not server_mode: return
	var sender := multiplayer.get_remote_sender_id()
	if not can_process_request(sender): return
	var normalized := code.strip_edges().to_upper()
	receive_shared_replay.rpc_id(sender, normalized, shelf.text_for(normalized) if is_valid_room_code(normalized) else "")

@rpc("any_peer", "call_remote", "reliable")
func request_recent_replays() -> void:
	if not server_mode: return
	var sender := multiplayer.get_remote_sender_id()
	if not can_process_request(sender): return
	receive_recent_replays.rpc_id(sender, shelf.recent())

@rpc("authority", "call_remote", "reliable")
func receive_replay_code(code: String) -> void:
	if code.is_empty() or is_valid_room_code(code):
		replay_code_received.emit(code)

@rpc("authority", "call_remote", "reliable")
func receive_shared_replay(code: String, text: String) -> void:
	if is_valid_room_code(code) and text.length() <= BattleReplay.MAX_SHARE_CHARS:
		shared_replay_received.emit(code, text)

@rpc("authority", "call_remote", "reliable")
func receive_recent_replays(list: Array) -> void:
	var clean: Array = []
	for entry in list.slice(0, ServerReplayShelf.RECENT_LIMIT):
		if not entry is Dictionary or not entry.get("code") is String or not is_valid_room_code(entry.code):
			continue
		if not entry.get("units") is Array or entry.units.size() != 2:
			continue
		var valid_decks := true
		for deck in entry.units:
			if not deck is Array:
				valid_decks = false
				break
			# Older shared replays carry three-unit decks.
			if not deck.all(func(kind): return kind is String) or not BattleModel._valid_deck(deck, BattleModel.UNIT_STATS, BattleModel.REPLAY_DECK_SIZES):
				valid_decks = false
				break
		if not valid_decks:
			continue
		var winner = entry.get("winner", -1)
		var ticks = entry.get("ticks", 0)
		if not Protocol._number_in_range(winner, -1, 2) or float(winner) != floorf(float(winner)) or not Protocol._number_in_range(ticks, 0, BattleReplay.MAX_TICKS) or float(ticks) != floorf(float(ticks)):
			continue
		var summary := {"code": String(entry.code), "units": entry.units.duplicate(true), "winner": int(winner), "ticks": int(ticks), "mode": "quick" if entry.get("mode", "") == "quick" else "room"}
		# Time fields are optional. Bad metadata must not hide an otherwise playable old summary.
		var stored_at = entry.get("stored_at")
		if Protocol._number_in_range(stored_at, 1, 9e9) and float(stored_at) == floorf(float(stored_at)):
			summary["stored_at"] = int(stored_at)
			var estimated = entry.get("stored_at_estimated", true)
			summary["stored_at_estimated"] = not estimated is bool or bool(estimated)
		clean.append(summary)
	recent_replays_received.emit(clean)
