extends "res://tests/ranked_wire_test.gd"
# Ranked games that end early and sign-ins during a Google key change, over real ENet/DTLS RPCs: leaving the ban
# phase frees the other player, leaving a battle still counts it for both, and a waiting sign-in gets an answer.
const FIX_PORT := 27979

var server
var alice
var bob

func start_ranked() -> String:
	events.clear()
	alice.start_ranked_match(); await create_timer(0.2).timeout; bob.start_ranked_match()
	await wait_for("alice", "ban"); await wait_for("bob", "ban")
	return String(server.sessions.peer_to_room.get(bob.multiplayer.get_unique_id(), ""))

func battles(client) -> int:
	var modes: Dictionary = server.accounts.accounts[server.peer_accounts[client.multiplayer.get_unique_id()]].meta.modes
	return int(modes.get("ranked", {}).get("battles", 0))

func run() -> void:
	create_timer(60.0).timeout.connect(func(): printerr("review fixes watchdog"); quit(1))
	key = Crypto.new().generate_rsa(2048)
	var directory := "user://review_fixes_%d" % Time.get_ticks_usec()
	server = make_controller("Server")
	if not server.start_dedicated_server(FIX_PORT): quit(1); return
	server.configure_accounts(directory, false)
	server.google.keys = {"test-key": key}
	alice = make_controller("alice"); bob = make_controller("bob")
	for client in [alice, bob]: client.connect_to_server("127.0.0.1", FIX_PORT)
	var deadline := Time.get_ticks_msec() + 6000
	while [alice, bob].any(func(client): return client.client_connection_state != "lobby") and Time.get_ticks_msec() < deadline:
		await create_timer(0.03).timeout
	for client in [alice, bob]: client.client_transport_verified = true
	await sign_up(alice, "alice", "마왕")
	await sign_up(bob, "bob", "용사")

	# Un-readying during the bans does nothing; leaving calls the battle off for the player who stayed.
	var code := await start_ranked()
	var bob_id: int = bob.multiplayer.get_unique_id()
	bob.request_session_ready.rpc_id(1, false)
	await create_timer(0.3).timeout
	check(server.sessions.rooms[code].members[bob_id].ready, "a player cannot un-ready during the ban phase")
	bob.request_session_leave.rpc_id(1)
	check(String(await wait_for("alice", "error")).contains("취소"), "the player who stayed is told the ranked game was called off")
	await create_timer(0.2).timeout
	check(server.ranked_bans.is_empty() and server.sessions.rooms.is_empty() and server.registry.matches.is_empty() and alice.client_connection_state == "lobby", "leaving the ban phase leaves no room, match or waiting player behind")

	# Leaving a running ranked game: the result and the battle count for both.
	code = await start_ranked()
	server.ranked_bans[code].deadline = 0
	await wait_for("alice", "match"); await wait_for("bob", "match")
	bob.request_session_leave.rpc_id(1)
	var won = await wait_for("alice", "ranked")
	check(won is Dictionary and won.outcome == "wins", "the player who stayed wins")
	check(battles(alice) == 1 and battles(bob) == 1, "the battle counts for gold, quests and battle time")
	check(server.meta_matches.is_empty() and server.ranked_matches.is_empty() and server.models.is_empty(), "nothing of the match stays in memory")
	check(server.accounts.dirty and server.accounts.save_due > 0.0, "everyday changes wait to be written together")
	check(server.pending_persistence_count() > 0, "the server does not update itself while changes wait")
	await create_timer(server.accounts.SAVE_DELAY + 0.5).timeout
	check(not server.accounts.dirty, "and are written a moment later")

	# Google changed its keys moments after the last fetch: the sign-in waits for the next one and is answered.
	server.google.keys = {"older-key": key}
	server.jwks_http = HTTPRequest.new(); server.jwks_http.timeout = 2.0; server.add_child(server.jwks_http)
	server.jwks_http.set_https_proxy("127.0.0.1", 9) # nothing listens there: the test never reaches Google
	server.jwks_http.request_completed.connect(func(result, status, _headers, body): server.AccountFlow._on_keys(server, result, status, body))
	server.jwks_elapsed = 3.0
	alice.request_session_leave.rpc_id(1)
	events.clear()
	alice.account_request_nonce()
	var nonce = await wait_for("alice", "nonce")
	alice.account_sign_in(AccountTest.token(key, AccountTest.claims(String(nonce), int(Time.get_unix_time_from_system()), {"sub": "google-alice"})))
	await create_timer(0.5).timeout
	check(server.pending_logins.size() == 1 and events.get("alice:account") == null, "the sign-in waits while the server may not ask Google again yet")
	var answer = await wait_for("alice", "account")
	if answer == null: answer = await wait_for("alice", "account")
	check(answer is Dictionary and server.pending_logins.is_empty(), "a waiting sign-in is always answered")

	for client in [alice, bob]: client.disconnect_from_server()
	await create_timer(0.2).timeout
	server.multiplayer.multiplayer_peer.close()
	preload("res://scripts/ServerBackup.gd")._remove_tree(directory)
	if failures == 0: print("PASS: %d review fix wire checks" % checks)
	quit(1 if failures else 0)
