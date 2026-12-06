extends RefCounted
## Bounded tactical planning. Reads only own hand and public opponent information.
const Keywords = preload("res://scripts/CardKeywords.gd")
const MAIN_1 = 0
const BLOCK = 2
const MAIN_2 = 3
const TARGETED = ["tap_damage_1", "talent_buff", "bounce", "backflow", "sacrifice_draw_3", "steal_control"]

static func has(card: Dictionary, ability: String) -> bool:
	return card.get("abilities", []).has(ability)

static func card_value(card: Dictionary) -> float:
	var value = 1.5 + maxf(0, card.get("attack", 0)) * 1.6 + maxf(0, card.get("base_defense", card.get("defense", 0))) * 0.75
	for ability in ["飛行", "先制", "警戒", "吸命", "再循", "封鎖"]:
		if has(card, ability): value += 2.5
	if has(card, "不攻"): value -= card.get("attack", 0) * 0.8
	if has(card, "不防"): value -= 1.5
	return maxf(1, value)

static func can_block(attacker: Dictionary, blocker: Dictionary) -> bool:
	return Keywords.block_reason(attacker, blocker).is_empty()

static func can_attack(card: Dictionary) -> bool:
	return card.get("can_attack", false) and not card.get("is_tapped", false) and not has(card, "不攻") and card.get("attack", 0) > 0

static func _strike(source: Dictionary, target: Dictionary, life: Array, owner: int):
	var damage = source.get("attack", 0)
	target.defense -= damage
	if has(source, "吸命"): life[owner] += damage

static func _fight(att: Dictionary, blo: Dictionary, life: Array):
	var att_first = has(att, "先制")
	var blo_first = has(blo, "先制")
	var att_dealt = false
	var blo_dealt = false
	if att_first and not blo_first:
		_strike(att, blo, life, 0)
		att_dealt = att.attack > 0
		if blo.defense > 0:
			_strike(blo, att, life, 1)
			blo_dealt = blo.attack > 0
	elif blo_first and not att_first:
		_strike(blo, att, life, 1)
		blo_dealt = blo.attack > 0
		if att.defense > 0:
			_strike(att, blo, life, 0)
			att_dealt = att.attack > 0
	else:
		_strike(att, blo, life, 0)
		att_dealt = att.attack > 0
		_strike(blo, att, life, 1)
		blo_dealt = blo.attack > 0
	# Match the engine's post-combat special-ability rules.
	if (has(att, "自爆") and att_dealt) or (has(blo, "自爆") and blo_dealt):
		att.defense = 0
		blo.defense = 0
	if has(att, "特攻") and att_dealt: att.defense = 0
	if has(blo, "特攻") and blo_dealt: blo.defense = 0


static func _combat_copy(card: Dictionary) -> Dictionary:
	return {"instance_id": card.instance_id, "attack": card.attack, "defense": card.defense,
		"base_attack": card.get("base_attack", card.attack), "base_defense": card.get("base_defense", card.defense),
		"abilities": card.get("abilities", [])}

static func combat_outcome(attackers: Array, defenders: Array, assignments: Dictionary, attack_life: int, defend_life: int) -> Dictionary:
	var attacks = []
	var blocks = []
	for card in attackers: attacks.append(_combat_copy(card))
	for card in defenders: blocks.append(_combat_copy(card))
	var life = [attack_life, defend_life]
	var blocker_map = {}
	for blocker in blocks: blocker_map[blocker.instance_id] = blocker
	for attacker in attacks:
		var blockers = assignments.get(attacker.instance_id, [])
		if blockers.is_empty():
			life[1] -= attacker.attack
			if has(attacker, "吸命"): life[0] += attacker.attack
			if has(attacker, "特攻") and attacker.attack > 0: attacker.defense = 0
		else:
			for blocker_id in blockers:
				if blocker_map.has(blocker_id): _fight(attacker, blocker_map[blocker_id], life)
	# Resolve public death-burst collateral after combat, just as the game does.
	var all_cards = attacks + blocks
	var removed = {}
	var pending = []
	for card in all_cards:
		if card.defense <= 0: pending.append(card)
	while not pending.is_empty():
		var dead = pending.pop_front()
		if removed.has(dead.instance_id): continue
		removed[dead.instance_id] = true
		if has(dead, "死爆"):
			for card in all_cards:
				if removed.has(card.instance_id): continue
				card.defense -= 2
				if card.defense <= 0: pending.append(card)
	var remaining_attacks = []
	var remaining_blocks = []
	for card in attacks:
		if not removed.has(card.instance_id): remaining_attacks.append(card)
	for card in blocks:
		if not removed.has(card.instance_id): remaining_blocks.append(card)
	return {"attackers": remaining_attacks, "defenders": remaining_blocks, "attack_life": life[0], "defend_life": life[1]}

static func _board_value(cards: Array) -> float:
	var score = 0.0
	for card in cards: score += card_value(card)
	return score

static func _defense_score(outcome: Dictionary) -> float:
	var score = _board_value(outcome.defenders) - _board_value(outcome.attackers)
	score += outcome.defend_life * 2.2 - outcome.attack_life * 0.3
	if outcome.defend_life <= 0: score -= 100000.0
	if outcome.attack_life <= 0: score += 100000.0
	return score

static func plan_blocks(attackers: Array, defenders: Array, attack_life: int, defend_life: int, beam_width: int = 32) -> Dictionary:
	if attackers.is_empty():
		return {"assignments": {}, "outcome": combat_outcome([], defenders, {}, attack_life, defend_life)}
	var available = []
	for card in defenders:
		if not card.get("is_tapped", false) and not has(card, "不防"): available.append(card)
	# Resolve flexible/high-value blockers first, keeping multiple candidate plans.
	available.sort_custom(func(a, b): return card_value(a) > card_value(b))
	var evaluation_budget = 96 if beam_width <= 12 else 600
	var effective_width = mini(beam_width, maxi(1, int(float(evaluation_budget) / maxf(1, available.size() * (attackers.size() + 1)))))
	var beam = [{"assignments": {}, "score": 0.0}]
	for blocker in available:
		var candidates = []
		for node in beam:
			var choices = [""]
			for attacker in attackers:
				if can_block(attacker, blocker): choices.append(attacker.instance_id)
			for target in choices:
				var assignment = node.assignments.duplicate(true)
				if target != "":
					if not assignment.has(target): assignment[target] = []
					assignment[target].append(blocker.instance_id)
				var outcome = combat_outcome(attackers, defenders, assignment, attack_life, defend_life)
				candidates.append({"assignments": assignment, "score": _defense_score(outcome)})
		candidates.sort_custom(func(a, b): return a.score > b.score)
		beam = candidates.slice(0, mini(effective_width, candidates.size()))
	var best = beam[0].assignments
	return {"assignments": best, "outcome": combat_outcome(attackers, defenders, best, attack_life, defend_life)}

static func choose_attackers(me: Dictionary, opponent: Dictionary) -> Array:
	var available = []
	for card in me.played_cards:
		if can_attack(card): available.append(card)
	if available.is_empty(): return []
	var candidates = [[]]
	if available.size() <= 4:
		for mask in range(1, 1 << available.size()):
			var subset = []
			for i in range(available.size()):
				if mask & (1 << i): subset.append(available[i])
			candidates.append(subset)
	else:
		candidates.append(available)
		for i in range(mini(available.size(), 8)):
			candidates.append([available[i]])
			var subset = available.duplicate()
			subset.remove_at(i)
			candidates.append(subset)
	var best_score = -INF
	var best = []
	for attackers in candidates:
		var defense = plan_blocks(attackers, opponent.played_cards, me.life, opponent.life, 12)
		var outcome = defense.outcome
		var score = _board_value(outcome.attackers) - _board_value(attackers) + _board_value(opponent.played_cards) - _board_value(outcome.defenders)
		score += (opponent.life - outcome.defend_life) * 2.3 + (outcome.attack_life - me.life) * 1.5
		if outcome.defend_life <= 0: score += 100000.0
		if outcome.attack_life <= 0: score -= 100000.0
		# Preserve blockers when tapping out would expose a lethal counterattack.
		if outcome.defend_life > 0:
			var reserves = []
			var chosen_ids = []
			for attacker in attackers: chosen_ids.append(attacker.instance_id)
			for card in me.played_cards:
				if not chosen_ids.has(card.instance_id) and not card.get("is_tapped", false): reserves.append(card)
			for survivor in outcome.attackers:
				if has(survivor, "警戒"): reserves.append(survivor)
			var counterattack = []
			for enemy in outcome.defenders:
				if not has(enemy, "不攻") and enemy.attack > 0:
					var next_turn = enemy.duplicate(true)
					next_turn.is_tapped = false
					next_turn.attack = next_turn.base_attack
					next_turn.defense = next_turn.base_defense
					counterattack.append(next_turn)
			var healed_reserves = []
			for reserve in reserves:
				var healed = _combat_copy(reserve)
				healed.attack = healed.base_attack
				healed.defense = healed.base_defense
				healed_reserves.append(healed)
			var counter = plan_blocks(counterattack, healed_reserves, outcome.defend_life, outcome.attack_life, 6).outcome
			if counter.defend_life <= 0: score -= 50000.0
			else: score -= maxf(0, outcome.attack_life - counter.defend_life) * 0.8
		if score > best_score:
			best_score = score
			best = attackers
	var ids = []
	for card in best: ids.append(card.instance_id)
	return ids

static func choose_target(me: Dictionary, opponent: Dictionary, effect: String, phase: int = MAIN_1) -> String:
	if effect != "damage_2" and effect not in TARGETED: return ""
	var best = ""
	var best_score = -INF
	if effect == "damage_2" and opponent.life <= 2: return "player_" + str(opponent.peer_id)
	var targets = opponent.played_cards
	if effect in ["talent_buff", "sacrifice_draw_3"]: targets = me.played_cards
	if effect == "backflow": targets = opponent.mana_cards
	for target in targets:
		var score = card_value(target)
		match effect:
			"damage_2", "tap_damage_1":
				var damage = 2 if effect == "damage_2" else 1
				score = card_value(target) + 5 if target.defense <= damage else 0.5
				if effect == "tap_damage_1" and not target.get("is_tapped", false): score += 2.0
			"talent_buff":
				if not target.get("abilities", []).is_empty() or target.get("effect", "") != "": continue
				if phase != BLOCK and not can_attack(target): continue
				if phase == BLOCK and (target.get("is_tapped", false) or has(target, "不防")): continue
				score = target.defense * 2.0 + target.attack
			"sacrifice_draw_3":
				score = -card_value(target)
				if has(target, "死引"): score += 5
			"backflow":
				if target.get("effect", "") == "euphoria": continue
				score = 2.0 + target.get("mana_cost", 0) * 0.1
			"steal_control":
				if has(target, "不攻"): score -= 8
		if score > best_score:
			best_score = score
			best = target.instance_id
	if effect == "damage_2" and best_score < 3: return "player_" + str(opponent.peer_id)
	return best

static func _ready_attack_count(me: Dictionary) -> int:
	var count = 0
	for card in me.played_cards:
		if can_attack(card): count += 1
	return count

static func play_score(card: Dictionary, me: Dictionary, opponent: Dictionary, phase: int) -> float:
	var effect = card.get("effect", "")
	var entity = card.get("card_type", "entity") == "entity"
	var score = card_value(card) if entity else 0.0
	var target = choose_target(me, opponent, effect, phase)
	if effect in TARGETED and target.is_empty():
		return score if entity else -INF
	match effect:
		"damage_2":
			if opponent.life <= 2: return 100000.0
			var kill = 0.0
			for enemy in opponent.played_cards:
				if enemy.instance_id == target and enemy.defense <= 2: kill = card_value(enemy) + 4
			score += maxf(2, kill)
		"tap_damage_1":
			for enemy in opponent.played_cards:
				if enemy.instance_id == target: score += card_value(enemy) + 3 if enemy.defense <= 1 else (4.0 if phase == MAIN_1 and _ready_attack_count(me) > 0 and not enemy.get("is_tapped", false) else -2.0)
		"draw_1": score += 6 if me.deck.size() > 0 else -100000.0
		"draw_2_discard_1": score += 6 if me.deck.size() >= 2 else -100000.0
		"godly_whim": score += 8 if me.deck.size() >= 6 else -100000.0
		"sacrifice_draw_3":
			if me.deck.size() < 3: return -INF
			for own in me.played_cards:
				if own.instance_id == target: score += 9 - card_value(own)
		"heal_3": score += 3.0 if me.life <= 12 else 0.5
		"aoe_damage_2":
			if opponent.played_cards.is_empty(): return -INF
			for enemy in opponent.played_cards: score += card_value(enemy) + 2 if enemy.defense <= 2 else 1.0
		"bounce":
			for enemy in opponent.played_cards:
				if enemy.instance_id == target: score += card_value(enemy) * 0.7
		"talent_buff", "atk_buff_all_2", "half_life_atk_buff_3":
			if phase != MAIN_1 and phase != BLOCK: return -INF
			var ready = _ready_attack_count(me)
			if phase == BLOCK: return 6 if not target.is_empty() else -INF
			if ready == 0: return -INF
			score += ready * 4
			if effect == "half_life_atk_buff_3" and me.life <= 6: return -INF
		"reanimate_1":
			var found = false
			for dead in me.graveyard:
				if dead.get("card_type", "entity") == "entity": found = true
			if not found: return -INF
			score += 7
		"steal_card", "discard_hand":
			if opponent.hand.size() == 0: return -INF
			score += 5
		"backflow": score += 2
		"skip_opponent_turn": score += 6
		"steal_control": score += 12 if phase == MAIN_1 else -20
		"euphoria": return -INF # Avoid granting the opponent free mana without a follow-up.
		"lightning_storm":
			if _board_value(opponent.played_cards) <= _board_value(me.played_cards): return -INF
			score += 5
	if entity and has(card, "迅速") and phase == MAIN_1: score += card.attack * 1.5
	return score

static func legal_card(card: Dictionary, me: Dictionary, opponent: Dictionary, phase: int) -> bool:
	if card.get("mana_cost", 0) > me.current_mana: return false
	if card.get("play_restriction", "") == "max_mana_1" and me.max_mana != 1: return false
	if has(card, "限召") and phase != MAIN_1: return false
	if phase == BLOCK and (card.get("card_type", "entity") != "echo" or card.get("timing", "") != "declare_blockers"): return false
	for player in [me, opponent]:
		for permanent in player.played_cards:
			if has(permanent, "封鎖") and me.get("cards_played_this_turn", 0) >= 1: return false
	return true

static func choose_play(me: Dictionary, opponent: Dictionary, phase: int) -> Dictionary:
	var best = {}
	var best_score = 0.0
	for card in me.hand:
		if not legal_card(card, me, opponent, phase): continue
		var score = play_score(card, me, opponent, phase)
		if score <= 0: continue
		var remaining = me.duplicate()
		remaining.hand = []
		for other in me.hand:
			if other.instance_id != card.instance_id: remaining.hand.append(other)
		remaining.current_mana -= card.mana_cost
		var priority = score + _hand_potential(remaining, opponent, phase) * 0.7
		if priority > best_score:
			best_score = priority
			best = {"id": card.instance_id, "target": choose_target(me, opponent, card.get("effect", ""), phase), "score": score}
	return best

static func keep_value(card: Dictionary, me: Dictionary, opponent: Dictionary) -> float:
	var score = maxf(1, play_score(card, me, opponent, MAIN_1))
	if card.get("mana_cost", 0) > me.max_mana + 2: score *= 0.35
	if card.get("card_type", "entity") == "entity" and me.played_cards.is_empty(): score += 5
	return score

static func choose_discard(me: Dictionary, opponent: Dictionary) -> String:
	var best = ""
	var lowest = INF
	for card in me.hand:
		var score = keep_value(card, me, opponent)
		if score < lowest:
			lowest = score
			best = card.instance_id
	return best

static func _hand_potential(me: Dictionary, opponent: Dictionary, phase: int) -> float:
	# A small knapsack compares useful combinations rather than hand order.
	var mana = mini(40, int(me.current_mana))
	var scores = []
	scores.resize(mana + 1)
	scores.fill(0.0)
	for card in me.hand:
		if not legal_card(card, me, opponent, phase): continue
		var value = play_score(card, me, opponent, phase)
		if value <= 0: continue
		var cost = maxi(0, int(card.mana_cost))
		for budget in range(mana, cost - 1, -1):
			scores[budget] = maxf(scores[budget], scores[budget - cost] + value)
	return scores[mana]

static func choose_mana(me: Dictionary, opponent: Dictionary, phase: int) -> String:
	if me.get("mana_played_this_turn", false) or me.hand.size() <= 1: return ""
	var immediate = choose_play(me, opponent, phase)
	if immediate.get("score", 0) >= 100000: return ""
	var before = _hand_potential(me, opponent, phase)
	var best = ""
	var best_score = 0.0
	for candidate in me.hand:
		if candidate.get("effect", "") == "euphoria": continue
		var next = me.duplicate()
		next.hand = me.hand.duplicate()
		for i in range(next.hand.size()):
			if next.hand[i].instance_id == candidate.instance_id:
				next.hand.remove_at(i)
				break
		next.max_mana += 1
		next.current_mana += 1
		var future_need = 0.0
		for card in next.hand:
			if card.mana_cost > me.max_mana: future_need = maxf(future_need, 5.0 if card.mana_cost <= next.max_mana else 2.5)
		var score = _hand_potential(next, opponent, phase) - before + future_need - keep_value(candidate, me, opponent) * 0.3
		if score > best_score:
			best_score = score
			best = candidate.instance_id
	return best

static func choose_defensive_play(me: Dictionary, opponent: Dictionary, attackers: Array) -> Dictionary:
	var baseline = plan_blocks(attackers, me.played_cards, opponent.life, me.life)
	var best_gain = 3.0
	var best = {}
	for card in me.hand:
		if not legal_card(card, me, opponent, BLOCK): continue
		if card.get("effect", "") != "talent_buff": continue
		var evaluated = 0
		for i in range(me.played_cards.size()):
			if evaluated >= 8: break
			var target = me.played_cards[i]
			if not target.get("abilities", []).is_empty() or target.get("effect", "") != "": continue
			if target.get("is_tapped", false): continue
			evaluated += 1
			var board = me.played_cards.duplicate(true)
			board[i].attack += 5
			var improved = plan_blocks(attackers, board, opponent.life, me.life)
			var gain = _defense_score(improved.outcome) - _defense_score(baseline.outcome) - 5.0
			if gain > best_gain:
				best_gain = gain
				best = {"id": card.instance_id, "target": target.instance_id}
		break # Identical copies of this trick produce the same tactical choices.
	return best
