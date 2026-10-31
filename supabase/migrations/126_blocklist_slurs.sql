-- Replaces the word blocklist (moderation_blocklist, see 106) with the full current list:
-- profanity plus ethnic/racial/anti-LGBT slurs, a few hate-group terms and sexual terms.
-- Setting the whole value (not appending) means it is safe to re-run and never leaves
-- duplicates; it also drops the old 'ashole' entry. Same rules: whole words, no strike for a
-- blocklist-only hit (OpenAI still scores the same text and can strike on its own categories).
-- Missing-vowel spellings are listed by hand. The hit label is now "offensive language"
-- (moderation.ts). Entries with spaces are phrases (two or more words next to each other);
-- they need the phrase support in _shared/blocklist.ts, which an older deployed function
-- silently ignores.
update zz_config
set value = 'fuck, fucking, fucker, fucked, motherfucker, fck, fk, fuk, fuq, fcking, fckin, fcker, mthrfckr, shit, bullshit, sht, shyt, bullsht, bitch, bitches, btch, bch, btches, asshole, asshle, ass, azz, arse, bastard, bstrd, dickhead, dckhead, cock, cck, cunt, cnt, pussy, pssy, prick, prck, twat, twt, wanker, wnkr, slut, slt, whore, whr, douche, douchebag, dche, nigger, niggers, nigga, niggas, nggr, nggrs, ngga, nggas, darkie, darkies, jigaboo, jigaboos, gook, gooks, chinaman, chinamen, spic, spics, wetback, wetbacks, beaner, beaners, towelhead, towelheads, raghead, ragheads, kike, kikes, heeb, heebs, yid, yids, faggot, faggots, fagot, fagots, tranny, trannies, dago, dagos, wop, wops, gringo, gringos, coon, coons, skinhead, skinheads, redneck, rednecks, whitey, whiteys, whities, porchmonkey, porchmonkeys, sandnigger, sandniggers, porch monkey, porch monkeys, sand monkey, sand monkeys, jungle bunny, jungle bunnies, tar baby, tar babies, cotton picker, cotton pickers, camel jockey, camel jockeys, slant eye, slant eyes, race traitor, race traitors, white power, heil hitler, sieg heil, blow job, blow jobs, hand job, hand jobs, jerk off, cum shot, cum shots',
    description = 'Profanity and slur blocklist: comma-separated words and phrases, matched as whole words (case-insensitive; common character swaps, a * for one letter and spaced-out letters are caught automatically; an entry with spaces is a phrase; list missing-vowel spellings yourself). A hit blocks the text ("offensive language") but records no strike.'
where key = 'moderation_blocklist';
