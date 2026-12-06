extends RefCounted
## Player-facing rules shared by cards, inspection panels and combat validation.
const CORE_ABILITIES = ["飛行", "先制", "到達", "迅速", "限召", "警戒", "不攻", "不防", "吸命"]
const DEFINITIONS = {
	"迅速": ["出したターンから攻撃できる", "召喚したターンから攻撃できます。攻撃は自分の攻撃宣言で選びます。使用済みや「不攻」の制限は無視できません。メイン②に召喚した場合、そのターンの攻撃宣言はすでに終了しています。"],
	"飛行": ["飛行・到達にしか防がれない", "「飛行」または「到達」を持つ相手にだけブロックされます。通常の地上の攻撃をブロックすることもできます。"],
	"先制": ["相手より先に戦闘ダメージ", "戦闘相手より先にダメージを与えます。それで相手を倒せば反撃を受けません。両方が先制なら同時にダメージを与えます。"],
	"到達": ["飛行もブロックできる", "飛行を持つ相手もブロックできます。自分の攻撃が飛行になる能力ではありません。"],
	"限召": ["メイン①だけ召喚できる", "メイン①にだけ召喚できます。メイン②では召喚できません。"],
	"警戒": ["攻撃しても使用済みにならない", "攻撃しても使用済み（タップ）にならず、相手ターンのブロックに備えられます。同じ戦闘で何度も攻撃できる能力ではありません。"],
	"不攻": ["攻撃できない", "攻撃に参加できません。ブロックはできますが、「不防」も持つ場合はブロックもできません。"],
	"不防": ["ブロックできない", "相手の攻撃をブロックできません。「不攻」がなければ攻撃はできます。"],
	"吸命": ["与えたダメージ分ライフ回復", "このカードが与えたダメージと同じ分だけ、持ち主のライフが回復します。相手プレイヤーへの直接攻撃でも、エンティティ同士の戦闘でも有効です。"],
	"死爆": ["死亡時、全エンティティに2ダメージ", "このカードが場から墓地へ送られると、敵味方すべてのエンティティに2ダメージを与えます。"],
	"死引": ["死亡時、カードを1枚引く", "このカードが場から墓地へ送られると、持ち主がカードを1枚引きます。山札が空なら山札切れで敗北します。"],
	"自爆": ["戦闘で相手と自身を破壊", "戦闘相手にダメージを与えると、相手と自身を破壊します。先制で倒されてダメージを与えられなかった場合は発動しません。"],
	"特攻": ["ダメージを与えると自身を破壊", "戦闘でエンティティや相手プレイヤーにダメージを与えると、自身を破壊します。ダメージを与えられなかった場合は発動しません。"],
	"再循": ["自ターン開始時、エコーを回収", "自分のターン開始時、両プレイヤーの墓地からランダムなエコー1枚を自分の手札へ戻します。複数体いても回収は1枚です。"],
	"封鎖": ["双方、1ターンにカード1枚まで", "場にいる間、双方とも1ターンにカードを1枚まで使用できます。エンティティとエコーを合わせて数えます。マナとして置くカードは数えません。"],
	"接木": ["1マナで味方を取り込み強化", "メイン①に1マナを払い、このカードを自分の別のエンティティへドラッグします。対象を墓地へ送り、その攻撃力・耐久力を自身に永続的に加えます。能力は引き継ぎません。1ターンに1回です。"],
	"狂化": ["ライフ5以下なら＋3／＋3", "自分のライフが5以下なら攻撃力と耐久力が3ずつ増えます。ライフが6以上になると解除されます。"],
}

static func summary(card: Dictionary) -> String:
	var lines = []
	for ability in card.get("abilities", []):
		if DEFINITIONS.has(ability): lines.append(ability + "：" + DEFINITIONS[ability][0])
	var body = _body(card)
	if not body.is_empty() and (card.get("abilities", []).is_empty() or card.get("effect", "") != ""):
		lines.append(body)
	return "\n".join(lines)

static func _body(card: Dictionary) -> String:
	var body = card.get("description", "")
	for ability in DEFINITIONS:
		body = body.replace("[" + ability + "]", "")
	return body.replace("PLAY:", "登場時：").replace("USE:", "使用時：").strip_edges()

static func details(card: Dictionary) -> String:
	var lines = []
	var body = _body(card)
	if not body.is_empty() and (card.get("abilities", []).is_empty() or card.get("effect", "") != ""):
		lines.append(body)
	for ability in card.get("abilities", []):
		if DEFINITIONS.has(ability): lines.append("【" + ability + "】" + DEFINITIONS[ability][1])
	if card.get("timing", "") == "declare_blockers": lines.append("防御側のブロック宣言中にも使用できます。")
	if card.get("play_restriction", "") == "max_mana_1": lines.append("使用条件：自分の最大マナが1のときだけ。")
	if lines.is_empty(): lines.append("特殊能力なし。攻撃力と耐久力で戦うエンティティです。")
	return "\n\n".join(lines)

static func block_reason(attacker: Dictionary, blocker: Dictionary) -> String:
	if blocker.get("is_tapped", false): return "使用済みのためブロックできません。"
	var abilities = blocker.get("abilities", [])
	if abilities.has("不防"): return "不防：このカードはブロックできません。"
	if attacker.get("abilities", []).has("飛行") and not (abilities.has("飛行") or abilities.has("到達")):
		return "飛行へのブロックには「飛行」か「到達」が必要です。"
	return ""

static func status(card: Dictionary, zone: String, context: Dictionary) -> Dictionary:
	var abilities = card.get("abilities", [])
	if zone != "board":
		if zone == "hand" and abilities.has("迅速"):
			return {"badge": "迅速", "text": "召喚後すぐに攻撃宣言で選べます。", "ready": true}
		return {}
	if context.get("finished", false): return {"badge": "対戦終了", "text": "対戦は終了しています。", "ready": false}
	if context.get("attacking", false): return {"badge": "攻撃に参加", "text": "この戦闘の攻撃に選択されています。", "ready": true}
	if card.get("is_tapped", false):
		return {"badge": "使用済み", "text": "使用済み（タップ）：攻撃・ブロックできません。持ち主の次のターン開始時に戻ります。", "ready": false}
	var own = int(card.get("owner_id", -1)) == int(context.get("viewer", 1))
	if context.get("phase", -1) == 2 and own and context.get("turn", 1) != context.get("viewer", 1):
		if abilities.has("不防"): return {"badge": "ブロック不可", "text": "不防：相手の攻撃をブロックできません。", "ready": false}
		return {"badge": "ブロック可能", "text": "このカードを相手の攻撃カードへドラッグしてブロックします。登場ターンでもブロックできます。", "ready": true}
	if abilities.has("不攻"): return {"badge": "攻撃不可", "text": "不攻：攻撃には参加できません。", "ready": false}
	if own and context.get("turn", -1) == context.get("viewer", 1) and context.get("phase", -1) in [3, 4]:
		return {"badge": "攻撃宣言は終了", "text": "このターンの攻撃宣言は終了しています。迅速でも次の自分の攻撃宣言まで攻撃できません。", "ready": false}
	if not card.get("can_attack", false):
		return {"badge": "攻撃待ち", "text": "登場・復活などにより、今は攻撃できません。持ち主の次のターンから攻撃できます。ブロックは可能です（不防を除く）。", "ready": false}
	if own and context.get("turn", -1) == context.get("viewer", 1) and context.get("phase", -1) == 1:
		return {"badge": "攻撃可能", "text": "クリックで攻撃に参加・解除します。", "ready": true}
	return {"badge": "攻撃準備OK", "text": "持ち主の攻撃宣言で攻撃を選べます。", "ready": true}
