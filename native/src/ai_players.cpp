#include "ai_players.h"

#include <godot_cpp/core/class_db.hpp>

#include <algorithm>
#include <cmath>

using namespace godot;

namespace {

struct AINames {
	StringName core = "_core", resources = "resources", elapsed = "elapsed", winner = "winner";
	StringName unit_decks = "unit_decks", structure_decks = "structure_decks", spawn_cooldowns = "spawn_cooldowns";
	StringName structures = "structures", fallen = "fallen";
	StringName spawn_unit = "spawn_unit", place_structure = "place_structure", placement_error = "structure_placement_error";
	StringName unit_cost = "unit_cost", resource_capacity = "resource_capacity", last_unit = "last_unit";
	StringName side = "side", stage = "stage", policy = "policy", rng = "rng", timer = "timer", build_timer = "build_timer";
	StringName cursor = "cursor", order = "order", weights = "weights", state = "state";
	StringName spawn_timer = "spawn_timer", structure_timer = "structure_timer", spell_timer = "spell_timer";
	StringName unit_cursor = "unit_cursor", structure_cursor = "structure_cursor", current_elapsed = "_current_elapsed";
	String kind = "kind", hp = "hp", max_hp = "max_hp", damage = "damage", heal = "heal", x = "x", side_key = "side";
	String radius = "radius", effect = "effect", spell = "spell", zone = "zone", own = "own", max_count = "max_count";
	String cost = "cost", escort_kind = "escort_kind", generator = "generator", healer = "healer", undead = "undead";
	String no_resources = String::utf8("자원이 부족합니다.");
};
AINames *A = nullptr;

const char *ATTACK_ORDER[] = {"swordsman", "shield", "archer", "healer", "berserker", "warlock", "necromancer", "zombie", "paladin", "sniper", "demon_lord", "general", "bomber", "joker", "king", "hero", "raider", "preacher", "psychic", "shaman"};
const char *STRUCTURE_ORDER[] = {"generator", "wall", "swamp", "turret"};
const double STAGE_HP_SCALE[] = {1.32, 1.25, 1.24, 1.22, 1.36, 1.41, 1.70, 1.70};
const double STAGE_DAMAGE_SCALE[] = {1.25, 1.08, 1.13, 1.17, 1.28, 1.28, 1.60, 1.56};
const double STAGE_BONUS_INCOME[] = {0.00, 0.20, 0.81, 0.90, 1.60, 3.00, 2.70, 3.07};
const double STAGE_SPAWN_INTERVAL[] = {3.0, 2.3, 1.62, 1.50, 1.40, 1.30, 1.20, 1.10};
const double LONG_BATTLE_START = 180.0, LONG_BATTLE_STEP = 60.0;
const int64_t LONG_BATTLE_MAX_TIER = 6;
const double SPELL_CHECK_SECONDS = 1.0;

BattleCore *core_of(Object *model) {
	return Object::cast_to<BattleCore>(Object::cast_to<Object>(model->get(A->core)));
}

// GDScript's min(): the first unless the second is smaller.
double gd_min(double a, double b) { return a < b ? a : b; }

bool deck_has(Object *model, const StringName &decks, int64_t side, const String &kind) {
	Array all = model->get(decks);
	return Array(all[side]).has(kind);
}

double resource(Object *model, int64_t side) {
	Array values = model->get(A->resources);
	return double(values[side]);
}

int64_t owned_structures(Object *model, int64_t side, const String &kind) {
	Array values = model->get(A->structures);
	int64_t count = 0;
	for (int64_t i = 0; i < values.size(); i++) {
		Dictionary s = values[i];
		if (int64_t(s[A->side_key]) == side && String(s[A->kind]) == kind && double(s[A->hp]) > 0.0) count++;
	}
	return count;
}

bool spawn(Object *model, int64_t side, const String &kind) { return bool(model->call(A->spawn_unit, side, kind)); }
bool place(Object *model, int64_t side, const String &kind, double x) { return bool(model->call(A->place_structure, side, kind, x)); }
String placement_error(Object *model, int64_t side, const String &kind, double x) { return String(model->call(A->placement_error, side, kind, x)); }

bool is_spell(BattleCore *core, const String &kind) {
	Dictionary stats = core->structure_table().get(kind, Dictionary());
	return bool(stats.get(A->spell, false));
}

// BattleModel.tactic_zone().
void tactic_zone(BattleCore *core, int64_t side, const String &kind, double &lower, double &upper) {
	if (is_spell(core, kind)) {
		Dictionary stats = core->structure_table()[kind];
		if (String(stats.get(A->zone, "any")) != A->own) {
			lower = FIELD.field_left;
			upper = FIELD.field_right;
			return;
		}
	}
	lower = side == 0 ? FIELD.blue_build_min : FIELD.red_build_min;
	upper = side == 0 ? FIELD.blue_build_max : FIELD.red_build_max;
	if (kind == A->generator) {
		if (side == 0) upper = FIELD.blue_rear_max;
		else lower = FIELD.red_rear_min;
	}
}

// The order Godot's Array.sort_custom gives a list this short (an insertion sort: stable).
template <typename Better>
void sort_like_gdscript(std::vector<String> &values, Better better) {
	std::stable_sort(values.begin(), values.end(), better);
}

} // namespace

void ai_players_init_names() {
	if (A == nullptr) A = new AINames();
}

void ai_players_free_names() {
	delete A;
	A = nullptr;
}

// ---- ServerAI --------------------------------------------------------------------------------------------

void NativeServerAI::_bind_methods() {
	ClassDB::bind_method(D_METHOD("setup", "side", "stage"), &NativeServerAI::setup);
	ClassDB::bind_method(D_METHOD("copy_from", "server_ai"), &NativeServerAI::copy_from);
	ClassDB::bind_method(D_METHOD("update", "model", "delta"), &NativeServerAI::update);
	ClassDB::bind_static_method("NativeServerAI", D_METHOD("spell_target", "model", "side", "kind"), &NativeServerAI::spell_target);
	ClassDB::bind_method(D_METHOD("get_side"), &NativeServerAI::get_side);
	ClassDB::bind_method(D_METHOD("set_side", "value"), &NativeServerAI::set_side);
	ClassDB::bind_method(D_METHOD("get_stage"), &NativeServerAI::get_stage);
	ClassDB::bind_method(D_METHOD("get_spawn_timer"), &NativeServerAI::get_spawn_timer);
	ClassDB::bind_method(D_METHOD("set_spawn_timer", "value"), &NativeServerAI::set_spawn_timer);
	ADD_PROPERTY(PropertyInfo(Variant::INT, "side"), "set_side", "get_side");
	ADD_PROPERTY(PropertyInfo(Variant::INT, "stage"), "", "get_stage");
	ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "spawn_timer"), "set_spawn_timer", "get_spawn_timer");
}

void NativeServerAI::setup(int64_t ai_side, int64_t difficulty_stage) {
	side = std::clamp<int64_t>(ai_side, 0, 1);
	stage = std::clamp<int64_t>(difficulty_stage, 1, 8);
}

void NativeServerAI::copy_from(Object *server_ai) {
	setup(int64_t(server_ai->get(A->side)), int64_t(server_ai->get(A->stage)));
	spawn_timer = double(server_ai->get(A->spawn_timer));
	structure_timer = double(server_ai->get(A->structure_timer));
	spell_timer = double(server_ai->get(A->spell_timer));
	unit_cursor = int64_t(server_ai->get(A->unit_cursor));
	structure_cursor = int64_t(server_ai->get(A->structure_cursor));
	current_elapsed = double(server_ai->get(A->current_elapsed));
}

int64_t NativeServerAI::long_battle_tier(double elapsed) const {
	if (elapsed < LONG_BATTLE_START) return 0;
	return std::min<int64_t>(LONG_BATTLE_MAX_TIER, 1 + int64_t((elapsed - LONG_BATTLE_START) / LONG_BATTLE_STEP));
}

void NativeServerAI::update(Object *model, double delta) {
	if (int64_t(model->get(A->winner)) != -1) return;
	double elapsed = double(model->get(A->elapsed));
	current_elapsed = elapsed;
	Array resources = model->get(A->resources);
	double bonus_income = STAGE_BONUS_INCOME[stage - 1] * delta;
	resources[side] = gd_min(double(model->call(A->resource_capacity, side)), double(resources[side]) + bonus_income);
	int64_t endurance_tier = long_battle_tier(elapsed);
	if (endurance_tier > 0) {
		resources[side] = gd_min(double(model->call(A->resource_capacity, side)), double(resources[side]) + double(endurance_tier) * 0.5 * delta);
	}
	spawn_timer -= delta;
	structure_timer += delta;
	if (spawn_timer <= 0.0) try_spawn(model);
	if (stage >= 3 && structure_timer >= 9.0 - double(stage - 1) * 0.5) try_place_structure(model);
	spell_timer += delta;
	if (spell_timer >= SPELL_CHECK_SECONDS) {
		spell_timer = 0.0;
		try_cast_spell(model);
	}
}

Tactical NativeServerAI::tactical_state(Object *model) const {
	Tactical state;
	BattleCore *core = core_of(model);
	double base_x = side == 0 ? FIELD.field_left : FIELD.field_right;
	for (const Unit &unit : core->current_units()) {
		if (unit.hp <= 0.0) continue;
		const KindInfo &info = core->kind_info(unit.kind);
		if (unit.side == side) {
			state.own++;
			if (unit.kind >= int(state.counts.size())) state.counts.resize(unit.kind + 1, 0);
			state.counts[unit.kind]++;
			if (unit.range <= 50.0) state.frontline++;
			int64_t stacks = unit.has_support_stacks ? unit.support_stacks : 0;
			if (unit.damage > 0.0 && stacks < FIELD.support_max_stacks) state.buff_need++;
		} else {
			state.enemy++;
			if (unit.range <= 50.0) state.enemy_melee++;
			else state.enemy_backline++;
			if (info.tags.has(A->undead)) state.enemy_undead++;
			double distance = std::fabs(unit.x - base_x);
			if (distance < state.distance) {
				state.distance = distance;
				state.nearest_enemy = unit.x;
			}
		}
	}
	state.danger = state.distance < 330.0;
	return state;
}

double NativeServerAI::unit_score(BattleCore *core, const String &kind, const Tactical &s) const {
	int k = core->known_kind(kind);
	double count = double(s.count(k));
	int64_t limit = k >= 0 ? core->kind_info(k).field_limit : 0;
	if (kind == "shield") return (s.danger || (s.frontline == 0 && s.own > 0) ? 85.0 : 45.0) - count * 12.0;
	if (kind == "swordsman") return 49.0 - count * 5.0;
	if (kind == "berserker") return (s.frontline == 0 ? 65.0 : 55.0) - count * 7.0;
	if (kind == "archer") return (s.frontline > 0 ? 68.0 : 50.0) - count * 7.0;
	if (kind == "paladin") return (s.enemy_undead > 0 ? 74.0 : 56.0) - count * 8.0;
	if (kind == "sniper") return (s.frontline > 0 && s.enemy_backline > 0 ? 66.0 : 44.0) - count * 12.0;
	if (kind == "zombie") return (s.danger || s.frontline == 0 ? 70.0 : 52.0) - count * 7.0;
	if (kind == "warlock") return (s.enemy_melee >= 2 ? 82.0 : 62.0) - count * 18.0;
	if (kind == "necromancer") return (count == 0.0 && !s.danger ? 88.0 : 58.0) - count * 18.0;
	if (kind == "demon_lord") {
		if (count >= double(limit)) return -100.0;
		return s.frontline > 0 || s.danger ? 84.0 : 64.0;
	}
	if (kind == "general") return (s.enemy_backline > 0 ? 62.0 : 54.0) - count * 8.0;
	if (kind == "bomber") return (s.enemy_melee >= 3 ? 72.0 : 44.0) - count * 18.0;
	if (kind == "joker") return (s.enemy_backline > 0 ? 70.0 : 48.0) - count * 10.0;
	if (kind == "king" || kind == "hero") {
		if (count >= double(limit)) return -100.0;
		return s.danger ? 66.0 : 80.0;
	}
	if (kind == "raider") return 52.0 - count * 6.0;
	if (kind == "preacher") return (s.enemy_melee >= 2 ? 64.0 : 50.0) - count * 8.0;
	if (kind == "psychic") {
		if (count >= double(limit)) return -100.0;
		return s.enemy_backline > 0 ? 72.0 : 46.0;
	}
	if (kind == "shaman") return (s.enemy_melee >= 2 ? 70.0 : 54.0) - count * 14.0;
	if (kind == "healer") {
		if (s.buff_need < 2) return 2.0;
		return (count == 0.0 ? 96.0 : (double(s.buff_need) > count * 5.0 ? 72.0 : 8.0)) - count * 8.0;
	}
	return 0.0;
}

void NativeServerAI::try_spawn(Object *model) {
	BattleCore *core = core_of(model);
	Tactical state = tactical_state(model);
	double elapsed = double(model->get(A->elapsed));
	double structure_interval = 9.0 - double(stage - 1) * 0.5;
	if (stage >= 3 && elapsed >= structure_interval && elapsed < 120.0 && state.own >= 2 && !state.danger && deck_has(model, A->structure_decks, side, A->generator) && owned_structures(model, side, A->generator) == 0) {
		double generator_x = side == 0 ? FIELD.blue_build_min + 35.0 : FIELD.red_build_max - 35.0;
		String error = placement_error(model, side, A->generator, generator_x);
		if (error.is_empty() || error == A->no_resources) {
			if (place(model, side, A->generator, generator_x)) structure_timer = 0.0;
			spawn_timer = 0.5;
			return;
		}
	}
	if (state.own >= 32) {
		spawn_timer = 0.8;
		return;
	}
	Array cooldowns = model->get(A->spawn_cooldowns);
	Dictionary own_cooldowns = cooldowns[side];
	std::vector<String> available;
	for (const char *name : ATTACK_ORDER) {
		String kind = name;
		if (deck_has(model, A->unit_decks, side, kind) && double(own_cooldowns.get(kind, 0.0)) <= 0.0) available.push_back(kind);
	}
	if (available.empty()) {
		spawn_timer = 0.25;
		return;
	}
	if (stage <= 2) {
		size_t first = size_t(unit_cursor % int64_t(available.size()));
		std::rotate(available.begin(), available.begin() + first, available.end());
	} else {
		sort_like_gdscript(available, [&](const String &a, const String &b) { return unit_score(core, a, state) > unit_score(core, b, state); });
	}
	String preferred = available[0];
	int pk = core->known_kind(preferred);
	bool key_purchase = ((preferred == "necromancer" || preferred == "demon_lord" || preferred == "king" || preferred == "hero") && state.count(pk) == 0) ||
			(preferred == "warlock" && state.count(pk) == 0 && state.enemy_melee >= 2) ||
			(preferred == "healer" && state.count(pk) == 0 && state.buff_need >= 2) ||
			(preferred == "shield" && state.frontline == 0 && state.own > 0);
	bool clear_preference = state.own >= 2 && available.size() > 1 && unit_score(core, preferred, state) >= unit_score(core, available[1], state) + 8.0;
	if (stage >= 3 && (key_purchase || clear_preference) && !state.danger && resource(model, side) < double(model->call(A->unit_cost, side, preferred))) {
		spawn_timer = 0.5;
		return;
	}
	for (const String &kind : available) {
		if (stage >= 3 && kind == A->healer && unit_score(core, kind, state) <= 8.0) continue;
		if (spawn(model, side, kind)) {
			// A leader with an escort: ServerAI.gd hands the bonus to copies of its units (units_view()), which
			// changes nothing, so neither does this.
			int k = core->known_kind(kind);
			if (k < 0 || core->kind_info(k).stats.get(A->escort_kind, Variant()).get_type() == Variant::NIL) {
				apply_stage_unit_bonus(model->call(A->last_unit));
			}
			unit_cursor++;
			spawn_timer = STAGE_SPAWN_INTERVAL[stage - 1];
			return;
		}
	}
	spawn_timer = 0.25;
}

void NativeServerAI::apply_stage_unit_bonus(Dictionary unit) const {
	double endurance_scale = 1.0 + double(long_battle_tier(current_elapsed)) * 0.05;
	double hp_scale = STAGE_HP_SCALE[stage - 1] * endurance_scale;
	double damage_scale = STAGE_DAMAGE_SCALE[stage - 1] * endurance_scale;
	unit[A->max_hp] = double(unit[A->max_hp]) * hp_scale;
	unit[A->hp] = double(unit[A->max_hp]);
	unit[A->damage] = double(unit[A->damage]) * damage_scale;
	if (String(unit[A->kind]) == A->healer) unit[A->heal] = double(unit[A->heal]) * damage_scale;
}

bool NativeServerAI::try_cast_spell(Object *model) {
	BattleCore *core = core_of(model);
	Array decks = model->get(A->structure_decks);
	Array deck = Array(decks[side]).duplicate();
	for (int64_t i = 0; i < deck.size(); i++) {
		String kind = deck[i];
		if (!is_spell(core, kind)) continue;
		double x = spell_target(model, side, kind);
		if (std::isnan(x) || !placement_error(model, side, kind, x).is_empty()) continue;
		if (place(model, side, kind, x)) return true;
	}
	return false;
}

double NativeServerAI::spell_target(Object *model, int64_t side, const String &kind) {
	BattleCore *core = core_of(model);
	Dictionary stats = core->structure_table()[kind];
	double radius = double(stats.get(A->radius, 0.0));
	double base_x = side == 0 ? FIELD.field_left : FIELD.field_right;
	std::vector<const Unit *> enemies, allies;
	for (const Unit &unit : core->current_units()) {
		if (unit.hp <= 0.0) continue;
		(unit.side != side ? enemies : allies).push_back(&unit);
	}
	const double none = std::nan("");
	String effect = stats.get(A->effect, "");
	if (effect == "strike") {
		double damage = double(stats.get(A->damage, 0.0));
		double best_x = none;
		double best_value = 34.0;
		for (const Unit *enemy : enemies) {
			const Unit *struck = enemy;
			for (const Unit *other : enemies) {
				if (std::fabs(other->x - enemy->x) <= radius && other->hp > struck->hp) struck = other;
			}
			const KindInfo &info = core->kind_info(struck->kind);
			double cost = info.known && !info.summon ? double(info.stats.get(A->cost, 10.0)) : 10.0;
			double value = cost * std::min(1.0, damage / std::max(1.0, struck->hp));
			if (value > best_value) {
				best_value = value;
				best_x = enemy->x;
			}
		}
		return best_x;
	}
	if (effect == "blast" || effect == "freeze") {
		int64_t minimum = effect == "blast" ? 3 : 2;
		double best_x = none;
		int64_t best_count = 0;
		for (const Unit *enemy : enemies) {
			if (effect == "freeze" && std::fabs(enemy->x - base_x) > 420.0) continue;
			int64_t count = 0;
			for (const Unit *other : enemies) {
				if (std::fabs(other->x - enemy->x) <= radius) count++;
			}
			if (count > best_count) {
				best_count = count;
				best_x = enemy->x;
			}
		}
		return best_count >= minimum ? best_x : none;
	}
	if (effect == "bless") {
		double best_x = none;
		int64_t best_count = 0;
		for (const Unit *ally : allies) {
			bool contested = false;
			for (const Unit *enemy : enemies) {
				if (std::fabs(enemy->x - ally->x) <= 220.0) {
					contested = true;
					break;
				}
			}
			if (!contested) continue;
			int64_t count = 0;
			for (const Unit *other : allies) {
				if (std::fabs(other->x - ally->x) <= radius) count++;
			}
			if (count > best_count) {
				best_count = count;
				best_x = ally->x;
			}
		}
		return best_count >= 2 ? best_x : none;
	}
	if (effect == "resurrect") {
		Array fallen = model->get(A->fallen);
		if (Array(fallen[side]).size() < 4) return none;
		double lower = 0.0, upper = 0.0;
		tactic_zone(core, side, kind, lower, upper);
		double front = side == 1 ? lower : upper;
		for (const Unit *ally : allies) {
			front = side == 0 ? std::max(front, ally->x) : std::min(front, ally->x);
		}
		return std::clamp(front - (side == 0 ? 80.0 : -80.0), lower, upper);
	}
	return none;
}

void NativeServerAI::try_place_structure(Object *model) {
	structure_timer = 0.0;
	BattleCore *core = core_of(model);
	Tactical state = tactical_state(model);
	std::vector<String> available;
	for (const char *name : STRUCTURE_ORDER) {
		String kind = name;
		if (!deck_has(model, A->structure_decks, side, kind)) continue;
		Dictionary stats = core->structure_table()[kind];
		int64_t limit = int64_t(stats.get(A->max_count, 1));
		if (owned_structures(model, side, kind) < limit) available.push_back(kind);
	}
	if (available.empty()) return;
	auto has = [&](const char *kind) { return std::find(available.begin(), available.end(), String(kind)) != available.end(); };
	double build_min = side == 0 ? FIELD.blue_build_min : FIELD.red_build_min;
	double build_max = side == 0 ? FIELD.blue_build_max : FIELD.red_build_max;
	double enemy_x = state.nearest_enemy;
	double toward_base = side == 0 ? -1.0 : 1.0;
	double elapsed = double(model->get(A->elapsed));
	std::vector<String> candidates;
	if (state.danger && state.enemy_melee >= 2 && has("swamp") && enemy_x >= build_min - 70.0 && enemy_x <= build_max + 70.0) candidates.push_back("swamp");
	if (state.danger && has("wall")) candidates.push_back("wall");
	if (has("generator") && state.own > 0 && !state.danger && elapsed < 120.0) candidates.push_back("generator");
	if (state.enemy > 0 && has("turret") && state.distance < 650.0) candidates.push_back("turret");
	if (candidates.empty()) return;
	double swamp_radius = double(Dictionary(core->structure_table()["swamp"]).get(A->radius, 0.0));
	for (const String &kind : candidates) {
		double offset = kind == "turret" ? 110.0 : (kind == "wall" ? 25.0 : 0.0);
		double anchor = std::clamp(enemy_x + toward_base * offset, build_min, build_max);
		std::vector<double> positions = {anchor, anchor + toward_base * 80.0, anchor - toward_base * 80.0};
		if (kind == A->generator) positions = {side == 0 ? FIELD.blue_build_min + 35.0 : FIELD.red_build_max - 35.0};
		for (double x : positions) {
			if (x < build_min || x > build_max) continue;
			if (kind == "swamp" && std::fabs(x - enemy_x) > swamp_radius) continue;
			if (place(model, side, kind, x)) {
				structure_cursor++;
				return;
			}
		}
	}
}

// ---- AutoPlayer ------------------------------------------------------------------------------------------

void NativeAutoPlayer::_bind_methods() {
	ClassDB::bind_method(D_METHOD("copy_from", "player"), &NativeAutoPlayer::copy_from);
	ClassDB::bind_method(D_METHOD("update", "model", "delta"), &NativeAutoPlayer::update);
	ClassDB::bind_method(D_METHOD("get_side"), &NativeAutoPlayer::get_side);
	ClassDB::bind_method(D_METHOD("set_side", "value"), &NativeAutoPlayer::set_side);
	ClassDB::bind_method(D_METHOD("get_timer"), &NativeAutoPlayer::get_timer);
	ClassDB::bind_method(D_METHOD("set_timer", "value"), &NativeAutoPlayer::set_timer);
	ClassDB::bind_method(D_METHOD("get_build_timer"), &NativeAutoPlayer::get_build_timer);
	ClassDB::bind_method(D_METHOD("set_build_timer", "value"), &NativeAutoPlayer::set_build_timer);
	ClassDB::bind_method(D_METHOD("get_cursor"), &NativeAutoPlayer::get_cursor);
	ClassDB::bind_method(D_METHOD("set_cursor", "value"), &NativeAutoPlayer::set_cursor);
	ADD_PROPERTY(PropertyInfo(Variant::INT, "side"), "set_side", "get_side");
	ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "timer"), "set_timer", "get_timer");
	ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "build_timer"), "set_build_timer", "get_build_timer");
	ADD_PROPERTY(PropertyInfo(Variant::INT, "cursor"), "set_cursor", "get_cursor");
}

void NativeAutoPlayer::copy_from(Object *player) {
	side = int64_t(player->get(A->side));
	policy = player->get(A->policy);
	Ref<RandomNumberGenerator> source = player->get(A->rng);
	rng.instantiate();
	rng->set_state(source->get_state());
	timer = double(player->get(A->timer));
	build_timer = double(player->get(A->build_timer));
	cursor = int64_t(player->get(A->cursor));
	order = Array(player->get(A->order)).duplicate();
	weights = Dictionary(player->get(A->weights)).duplicate();
	tactics.instantiate();
	tactics->setup(side, 8);
}

double NativeAutoPlayer::score(BattleCore *core, const String &kind, const Tactical &state) const {
	return tactics->unit_score(core, kind, state) * (policy == "weighted" ? double(weights[kind]) : 1.0);
}

void NativeAutoPlayer::update(Object *model, double delta) {
	timer -= delta;
	build_timer -= delta;
	if (timer > 0.0) return;
	timer = rng->randf_range(0.35, 0.65);
	BattleCore *core = core_of(model);
	Tactical state = tactics->tactical_state(model);
	if (build_timer <= 0.0) {
		build_timer = 3.0;
		tactics->try_place_structure(model);
	}
	if (tactics->try_cast_spell(model)) return;
	// Reserve an early generator after establishing a small defending force.
	double elapsed = double(model->get(A->elapsed));
	if (elapsed > 8.0 && elapsed < 100.0 && state.own >= 2 && !state.danger && deck_has(model, A->structure_decks, side, A->generator) && owned_structures(model, side, A->generator) == 0) {
		double x = side == 0 ? FIELD.blue_build_min + 35.0 : FIELD.red_build_max - 35.0;
		String error = placement_error(model, side, A->generator, x);
		if (error.is_empty() || error == A->no_resources) {
			place(model, side, A->generator, x);
			return;
		}
	}
	if (state.own >= 32) return;
	std::vector<String> candidates;
	for (int64_t i = 0; i < order.size(); i++) candidates.push_back(order[i]);
	if (policy == "cycle") {
		size_t first = size_t(cursor % int64_t(candidates.size()));
		std::rotate(candidates.begin(), candidates.begin() + first, candidates.end());
	} else {
		sort_like_gdscript(candidates, [&](const String &a, const String &b) { return score(core, a, state) > score(core, b, state); });
	}
	String preferred = candidates[0];
	// Rotation means saving for the next card, rather than always replacing it with whichever cheap card is
	// currently affordable.
	if (policy == "cycle" && !state.danger) {
		if (spawn(model, side, preferred)) cursor++;
		return;
	}
	int pk = core->known_kind(preferred);
	bool key_purchase = ((preferred == "necromancer" || preferred == "demon_lord" || preferred == "king" || preferred == "hero") && state.count(pk) == 0) ||
			(preferred == "healer" && state.buff_need >= 2 && state.count(pk) == 0) ||
			(preferred == "shield" && state.frontline == 0 && state.own > 0);
	bool clear_preference = state.own >= 2 && score(core, preferred, state) >= score(core, candidates[1], state) + 8.0;
	if (!state.danger && (key_purchase || clear_preference) && resource(model, side) < double(model->call(A->unit_cost, side, preferred))) return;
	for (const String &kind : candidates) {
		if (policy != "cycle" && kind == A->healer && tactics->unit_score(core, kind, state) <= 8.0) continue;
		if (spawn(model, side, kind)) {
			cursor++;
			return;
		}
	}
}
