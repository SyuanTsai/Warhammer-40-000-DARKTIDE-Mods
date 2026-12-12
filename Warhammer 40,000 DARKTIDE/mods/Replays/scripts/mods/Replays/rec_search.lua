local S = {}

S.SUGGESTIONS = 4
S.LONGEST_FRAGMENT = 4

S.KIND_COLORS = {
	class = { 255, 255, 255, 255 },
	ability = { 255, 236, 112, 56 },
	blitz = { 255, 112, 204, 92 },
	aura = { 255, 236, 200, 80 },
	keystone = { 255, 172, 112, 236 },
	weapon = { 255, 160, 166, 74 },
	mode = { 255, 120, 180, 235 },
}
S.HINT_COLOR = { 255, 140, 140, 140 }

S.NODE_KINDS = { ability = "ability", tactical = "blitz", aura = "aura", keystone = "keystone" }
S.SLOT_KINDS = { slot_combat_ability = "ability", slot_grenade_ability = "blitz" }

S.NICKNAMES = {
	{ { "arby", "arbites", "bitees", "dog" }, { "c:adamant" } },
	{ { "zel" }, { "c:zealot" } },
	{ { "ganger" }, { "c:broker" } },
	{ { "HS" }, { "c:broker", "w:combatsword_p2" } },
	{ { "shout", "VoC" }, { "t:veteran_combat_ability_stagger_nearby_enemies" } },
	{ { "stealth", "invis" }, { "t:zealot_stealth", "t:veteran_invisibility_on_combat_ability" } },
	{ { "dash", "FotF" }, { "t:zealot_attack_speed_post_ability" } },
	{ { "book" }, { "t:zealot_bolstering_prayer" } },
	{ { "PBB" }, { "t:ogryn_special_ammo" } },
	{ { "charge", "bull rush" }, { "t:ogryn_charge", "t:ogryn_longer_charge" } },
	{ { "taunt" }, { "t:ogryn_taunt_shout" } },
	{ { "bubble", "wall" }, { "t:psyker_combat_ability_force_field" } },
	{ { "BTL" }, { "t:adamant_charge" } },
	{ { "lunchbox" }, { "t:broker_ability_stimm_field" } },
	{ { "rage" }, { "t:broker_ability_punk_rage" } },
	{ { "BB" }, { "t:psyker_grenade_smite", "t:psyker_brain_burst_improved" } },
	{ { "knife", "knives" }, { "t:psyker_grenade_throwing_knives", "t:zealot_throwing_knives", "w:combatknife_p1", "w:ogryn_combatblade_p1" } },
	{ { "box" }, { "t:ogryn_box_explodes" } },
	{ { "nuke" }, { "t:ogryn_grenade_frag" } },
	{ { "incendiary" }, { "t:zealot_flame_grenade" } },
	{ { "fire" }, { "t:cryptic_flamethrower", "w:flamer_p1", "t:zealot_flame_grenade" } },
	{ { "BLO" }, { "t:ogryn_leadbelcher_no_ammo_chance" } },
	{ { "FNP" }, { "t:ogryn_carapace_armor" } },
	{ { "HH" }, { "t:ogryn_passive_heavy_hitter" } },
	{ { "momentum", "IJ" }, { "t:zealot_quickness_passive" } },
	{ { "BP" }, { "t:zealot_fanatic_rage", "w:boltpistol_p1" } },
	{ { "MMF" }, { "t:veteran_snipers_focus" } },
	{ { "WS" }, { "t:veteran_weapon_switch_passive", "t:psyker_passive_souls_from_elite_kills" } },
	{ { "EP" }, { "t:psyker_empowered_ability" } },
	{ { "DD" }, { "t:psyker_new_mark_passive" } },
	{ { "EO" }, { "t:adamant_execution_order" } },
	{ { "TW" }, { "t:adamant_terminus_warrant" } },
	{ { "LW" }, { "t:adamant_disable_companion" } },
	{ { "HISTG", "HI-STG" }, { "p:hi%a*%-intensity shock ?troops? gauntlet" } },
	{ { "DS" }, { "w:combatsword_p3" } },
	{ { "TH" }, { "w:thunderhammer_2h_p1" } },
	{ { "PS", "psword" }, { "w:powersword_p1" } },
	{ { "PM", "pmaul" }, { "w:ogryn_powermaul_p1" } },
	{ { "GG" }, { "w:ogryn_gauntlet_p1" } },
	{ { "tacaxe" }, { "w:combataxe_p2" } },
	{ { "spoon" }, { "w:ogryn_club_p1", "w:combataxe_p3" } },
	{ { "purgatus" }, { "w:forcestaff_p2" } },
	{ { "trauma" }, { "w:forcestaff_p1" } },
	{ { "surge", "EK" }, { "w:forcestaff_p3" } },
	{ { "DC" }, { "w:combatsword_p1" } },
	{ { "PF", "pfalchion" }, { "w:powersword_p2" } },
	{ { "IAG" }, { "w:autogun_p1" } },
	{ { "ILG" }, { "w:lasgun_p1" } },
	{ { "BAG" }, { "w:autogun_p2" } },
	{ { "DB" }, { "w:shotgun_p2" } },
	{ { "CA" }, { "w:combataxe_p1" } },
	{ { "RB" }, { "w:powersword_2h_p1" } },
	{ { "flamethrower" }, { "w:flamer_p1" } },
	{ { "FGS" }, { "w:forcesword_2h_p1" } },
	{ { "FS" }, { "w:forcesword_p1" } },
}

S.ROMAN = { i = 1, v = 5, x = 10, l = 50, c = 100, d = 500, m = 1000 }

function S.lower(text)
	local utf8 = rawget(_G, "Utf8")

	return utf8 and utf8.lower(text) or string.lower(text)
end

function S.roman(numeral)
	local total, top = 0, 0

	for i = #numeral, 1, -1 do
		local value = S.ROMAN[string.sub(numeral, i, i)]

		if value < top then
			total = total - value
		else
			total, top = total + value, value
		end
	end

	return total
end

function S.marks(text)
	text = string.gsub(text, "%f[%w]mk%s*(%d+)", "mk%1")

	return (string.gsub(text, "%f[%w]mk%s*([ivxlcdm]+)(%a?)%f[^%w]", function(numeral, tail)
		return "mk" .. S.roman(numeral) .. tail
	end))
end

local function is_letter(byte)
	return byte ~= nil and (byte >= 48 and byte <= 57 or byte >= 65 and byte <= 90 or byte >= 97 and byte <= 122 or byte >= 128)
end

local function is_digit(byte)
	return byte ~= nil and byte >= 48 and byte <= 57
end

function S.starts_word(text, word)
	local exact_number = string.find(word, "%d$") ~= nil
	local from = 1

	while true do
		local s, e = string.find(text, word, from, true)

		if not s then
			return false
		end

		if not is_letter(string.byte(text, s - 1)) and not (exact_number and is_digit(string.byte(text, e + 1))) then
			return true
		end

		from = s + 1
	end
end

function S.whole_word(text, s, e)
	return not is_letter(string.byte(text, s - 1)) and not is_letter(string.byte(text, e + 1))
end

function S.by_name()
	local names = S.names

	if not names then
		names = {}

		for i = 1, #S.NICKNAMES do
			local entry = S.NICKNAMES[i]

			for j = 1, #entry[1] do
				names[S.lower(entry[1][j])] = entry
			end
		end

		S.names = names
	end

	return names
end

function S.query(text, terms)
	local words = {}

	for word in string.gmatch(S.marks(S.lower(tostring(text or ""))), "%S+") do
		words[#words + 1] = word
	end

	local names = S.by_name()
	local phrases = terms and terms.phrases or {}
	local longest = math.max(2, terms and terms.phrase_words or 2)
	local tokens = {}
	local i = 1

	while i <= #words do
		local used, entry = 1, nil

		for n = math.min(longest, #words - i + 1), 1, -1 do
			local phrase = table.concat(words, " ", i, i + n - 1)

			if names[phrase] or n > 1 and phrases[phrase] then
				used, entry = n, names[phrase]

				break
			end
		end

		tokens[#tokens + 1] = { text = table.concat(words, " ", i, i + used - 1), entry = entry }
		i = i + used
	end

	return tokens
end

function S.has(card, target)
	local pattern = string.match(target, "^p:(.+)$")

	if pattern then
		return string.find(card.search or "", pattern) ~= nil
	end

	return card.keys ~= nil and card.keys[target] == true
end

function S.token_matches(card, token)
	if S.starts_word(card.search or "", token.text) then
		return true
	end

	local targets = token.entry and token.entry[2] or {}

	for i = 1, #targets do
		if S.has(card, targets[i]) then
			return true
		end
	end

	return false
end

function S.card_matches(card, tokens)
	for i = 1, #tokens do
		if not S.token_matches(card, tokens[i]) then
			return false
		end
	end

	return true
end

function S.weapon_keys(item, keys)
	local from = 1

	while true do
		local s = string.find(item, "_", from, true)

		keys["w:" .. string.sub(item, 1, (s or 0) - 1)] = true

		if not s then
			return keys
		end

		from = s + 1
	end
end

function S.terms(cards, names)
	local terms, by_key, known = {}, {}, {}
	local function add(text, kind, hint)
		local key = string.lower(text)
		local term = by_key[key]

		if not term then
			term = { text = text, key = key, kind = kind, hint = hint, count = 0 }
			by_key[key] = term
			terms[#terms + 1] = term
		end

		term.count = term.count + 1

		return term
	end
	local function know(target, term)
		local list = known[target]

		if not list then
			list = {}
			known[target] = list
		end

		for i = 1, #list do
			if list[i] == term then
				return
			end
		end

		list[#list + 1] = term
	end
	local patterns = {}

	for i = 1, #S.NICKNAMES do
		local targets = S.NICKNAMES[i][2]

		for j = 1, #targets do
			local pattern = string.match(targets[j], "^p:(.+)$")

			if pattern then
				patterns[#patterns + 1] = { targets[j], pattern }
			end
		end
	end

	for c = 1, #cards do
		local card = cards[c]

		for i = 1, #(card.classes or {}) do
			local class = card.classes[i]

			know("c:" .. class.archetype, add(class.name, "class"))
		end

		for i = 1, #(card.talents or {}) do
			local talent = card.talents[i]

			know("t:" .. talent.id, add(talent.name, talent.kind))
		end

		for i = 1, #(card.weapon_list or {}) do
			local weapon = card.weapon_list[i]
			local term = add(weapon.family or weapon.name, "weapon")

			for key in pairs(S.weapon_keys(weapon.item, {})) do
				know(key, term)
			end
		end

		local modes = {}

		if card.difficulty and card.difficulty ~= "" then
			modes[#modes + 1] = card.difficulty
		end

		if card.havoc then
			modes[#modes + 1] = card.havoc
		end

		for i = 1, #(card.modifiers or {}) do
			modes[#modes + 1] = card.modifiers[i]
		end

		for i = 1, #modes do
			local term = add(modes[i], "mode")

			for j = 1, #patterns do
				if string.find(term.key, patterns[j][2]) then
					know(patterns[j][1], term)
				end
			end
		end
	end

	for i = 1, #S.NICKNAMES do
		local entry = S.NICKNAMES[i]
		local hints, kind, count, seen = {}, nil, 0, {}

		for j = 1, #entry[2] do
			local list = known[entry[2][j]] or {}

			for k = 1, #list do
				local term = list[k]

				if not seen[term] then
					seen[term] = true
					hints[#hints + 1] = term.text
					kind = kind or term.kind
					count = count + term.count
				end
			end
		end

		if #hints > 0 then
			for j = 1, #entry[1] do
				local name = entry[1][j]

				if not by_key[string.lower(name)] then
					add(name, kind, table.concat(hints, ", ")).count = count
				end
			end
		end
	end

	local longest = {}

	for i = 1, #terms do
		longest[i] = terms[i]
	end

	table.sort(longest, function(a, b)
		return #a.key > #b.key
	end)

	terms.longest = longest

	local phrases, most = {}, 2
	local function phrase(key)
		local _, spaces = string.gsub(key, " ", "")

		if spaces > 0 then
			phrases[key] = true
			most = math.max(most, spaces + 1)
		end
	end

	for key in pairs(names or {}) do
		phrase(key)
	end

	for i = 1, #terms do
		phrase(terms[i].key)
	end

	terms.phrases = phrases
	terms.phrase_words = most

	return terms
end

function S.fragments(text)
	local starts = {}
	local out = {}

	for s in string.gmatch(text, "()%S+") do
		starts[#starts + 1] = s
	end

	if #starts == 0 or string.find(text, "%s$") then
		return out
	end

	for n = math.min(S.LONGEST_FRAGMENT, #starts), 1, -1 do
		local from = starts[#starts - n + 1]

		out[#out + 1] = { from = from, words = n, key = string.lower(string.sub(text, from)) }
	end

	return out
end

function S.suggest(terms, text)
	local found, seen = {}, {}
	local fragments = S.fragments(text or "")

	for f = 1, #fragments do
		local fragment = fragments[f]
		local key = fragment.key

		for i = 1, #(terms or {}) do
			local term = terms[i]

			if not seen[term] and term.key ~= key then
				local score = string.sub(term.key, 1, #key) == key and 2 or S.starts_word(term.key, key) and 1 or 0

				if score > 0 then
					seen[term] = true
					found[#found + 1] = { term = term, from = fragment.from, words = fragment.words, score = score }
				end
			end
		end
	end

	table.sort(found, function(a, b)
		if a.words ~= b.words then
			return a.words > b.words
		elseif a.score ~= b.score then
			return a.score > b.score
		elseif a.term.count ~= b.term.count then
			return a.term.count > b.term.count
		end

		return a.term.key < b.term.key
	end)

	for i = #found, S.SUGGESTIONS + 1, -1 do
		found[i] = nil
	end

	return found
end

function S.apply(text, suggestion)
	return string.sub(text, 1, suggestion.from - 1) .. suggestion.term.text .. " "
end

function S.color_tag(color)
	return string.format("{#color(%d,%d,%d)}", color[2], color[3], color[4])
end

function S.colorize(text, terms)
	local longest = terms and terms.longest

	if not longest or text == "" then
		return text
	end

	local low = string.lower(text)
	local taken = {}
	local spans = {}

	for i = 1, #longest do
		local term = longest[i]
		local from = 1

		while true do
			local s, e = string.find(low, term.key, from, true)

			if not s then
				break
			end

			if S.whole_word(low, s, e) and not taken[s] and not taken[e] then
				for b = s, e do
					taken[b] = true
				end

				spans[#spans + 1] = { s, e, term }
			end

			from = s + 1
		end
	end

	if #spans == 0 then
		return text
	end

	table.sort(spans, function(a, b)
		return a[1] < b[1]
	end)

	local parts = {}
	local at = 1

	for i = 1, #spans do
		local span = spans[i]

		parts[#parts + 1] = string.sub(text, at, span[1] - 1)
		parts[#parts + 1] = S.color_tag(S.KIND_COLORS[span[3].kind] or S.KIND_COLORS.class)
		parts[#parts + 1] = string.sub(text, span[1], span[2])
		parts[#parts + 1] = "{#reset()}"
		at = span[2] + 1
	end

	parts[#parts + 1] = string.sub(text, at)

	return table.concat(parts)
end

function S.row_text(suggestion)
	local term = suggestion.term
	local text = S.color_tag(S.KIND_COLORS[term.kind] or S.KIND_COLORS.class) .. term.text .. "{#reset()}"

	if term.hint then
		text = text .. S.color_tag(S.HINT_COLOR) .. "   " .. term.hint .. "{#reset()}"
	end

	return text
end

return S
