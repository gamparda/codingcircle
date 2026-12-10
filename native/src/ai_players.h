#pragma once
// Native AI players for looking ahead (scripts/LookaheadAI.gd plays thousands of short battles per decision):
// ServerAI (scripts/ServerAI.gd) and AutoPlayer (scripts/AutoPlayer.gd) translated line by line, so a battle
// played by these comes out exactly as with the GDScript ones (tests/native_players_test.gd). They read the field
// straight from the engine's unit structs; every move still goes through BattleModel (spawn_unit,
// place_structure), so the rules stay in one place.

#include "battle_core.h"

#include <godot_cpp/classes/random_number_generator.hpp>

#include <limits>
#include <vector>

namespace godot {

// ServerAI.tactical_state(): what a side sees on the field when it decides.
struct Tactical {
	int64_t own = 0, enemy = 0, frontline = 0, buff_need = 0, enemy_melee = 0, enemy_undead = 0, enemy_backline = 0;
	std::vector<int64_t> counts; // by kind index
	double nearest_enemy = -1.0;
	double distance = std::numeric_limits<double>::infinity();
	bool danger = false;
	int64_t count(int kind) const { return kind >= 0 && kind < int(counts.size()) ? counts[kind] : 0; }
};

class NativeServerAI : public RefCounted {
	GDCLASS(NativeServerAI, RefCounted)

protected:
	static void _bind_methods();

public:
	int64_t side = 1;
	int64_t stage = 1;
	double spawn_timer = 0.0, structure_timer = 0.0, spell_timer = 0.0, current_elapsed = 0.0;
	int64_t unit_cursor = 0, structure_cursor = 0;

	void setup(int64_t ai_side, int64_t difficulty_stage);
	// A copy of a GDScript ServerAI's state.
	void copy_from(Object *server_ai);
	void update(Object *model, double delta);

	Tactical tactical_state(Object *model) const;
	double unit_score(BattleCore *core, const String &kind, const Tactical &state) const;
	bool try_cast_spell(Object *model);
	void try_place_structure(Object *model);
	static double spell_target(Object *model, int64_t side, const String &kind);

	int64_t get_side() const { return side; }
	void set_side(int64_t value) { side = value; }
	int64_t get_stage() const { return stage; }
	double get_spawn_timer() const { return spawn_timer; }
	void set_spawn_timer(double value) { spawn_timer = value; }

private:
	void try_spawn(Object *model);
	void apply_stage_unit_bonus(Dictionary unit) const;
	int64_t long_battle_tier(double elapsed) const;
};

class NativeAutoPlayer : public RefCounted {
	GDCLASS(NativeAutoPlayer, RefCounted)

protected:
	static void _bind_methods();

public:
	int64_t side = 0;
	String policy;
	Ref<RandomNumberGenerator> rng;
	Ref<NativeServerAI> tactics;
	double timer = 0.0, build_timer = 0.0;
	int64_t cursor = 0;
	Array order;
	Dictionary weights;

	// A copy of a GDScript AutoPlayer in its current state (same random state, so it plays on the same).
	void copy_from(Object *player);
	void update(Object *model, double delta);
	double score(BattleCore *core, const String &kind, const Tactical &state) const;

	int64_t get_side() const { return side; }
	void set_side(int64_t value) { side = value; }
	double get_timer() const { return timer; }
	void set_timer(double value) { timer = value; }
	double get_build_timer() const { return build_timer; }
	void set_build_timer(double value) { build_timer = value; }
	int64_t get_cursor() const { return cursor; }
	void set_cursor(int64_t value) { cursor = value; }
};

} // namespace godot

void ai_players_init_names();
void ai_players_free_names();
