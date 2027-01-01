package com.mova.analytics

import org.junit.Assert.assertEquals
import org.junit.Test
import java.util.Locale

/**
 * Spec 043 / AC-01: the spec's whole corpus must parse to the exact intent the Swift twin
 * produces. The expected block is the stdout of `Tools/QuickLogOracle` (the Swift parser run
 * standalone) pasted verbatim — never edit it to make this pass; regenerate it with
 * `swift run` in `Tools/QuickLogOracle` instead. The mirror literals in
 * `QuickLogParserTests.swift` guard the other direction.
 */
class QuickLogParserTest {

    private fun fmt(v: Double): String = String.format(Locale.ROOT, "%.6f", v)

    private fun render(line: String): String {
        val r = QuickLogParser.parse(line)
        val at = r.atMinutes?.toString() ?: "-"
        val payload = when (val i = r.intent) {
            is QuickLogIntent.Weight -> "weight kg=${fmt(i.kg)}"
            is QuickLogIntent.Food ->
                "food name=${i.name} kcal=${fmt(i.kcal)} meal=${i.meal?.storageToken ?: "-"}"
            is QuickLogIntent.Caffeine -> "caffeine mg=${i.mg?.let { fmt(it) } ?: "-"}"
            is QuickLogIntent.Note -> "note=${i.text}"
            QuickLogIntent.Invalid -> "invalid"
        }
        return "\u00AB$line\u00BB|at=$at|$payload"
    }

    private val corpus = listOf(
        "",
        "   ",
        "75.2 kg",
        "75.2 KG",
        "75kg",
        "180 lb",
        "180lbs",
        "weight 75",
        "weight: 75",
        "weigh 75.2 kg",
        "kg 75",
        "0 kg",
        "-75 kg",
        "75",
        "weight",
        "kg",
        "coffee",
        "coffee 80mg",
        "coffee 80 mg",
        "coffee 650",
        "espresso",
        "green tea",
        "energy drink 100mg",
        "pre-workout",
        "team meeting",
        "morning coffee run",
        "coffee.",
        "Tea!",
        "weight 75lb",
        "pasta 650 kcal",
        "pasta 650kcal",
        "lunch pasta 650",
        "lunch pasta 650 kcal",
        "breakfast 600",
        "dinner chicken and rice 800 kcal",
        "snack 200 kcal",
        "snack",
        "650 kcal",
        "0 kcal",
        "kcal 300",
        "tea and biscuits 300 kcal",
        "café croissant 320 kcal",
        "ramen 500 kcal",
        "coffee @16:30",
        "pasta 650 kcal @8:05",
        "75.2 kg @7:30",
        "bad day @18:00",
        "coffee @8",
        "@25:99",
        "had a rough night",
        "WEIGHT 75.5KG",
    )

    @Test
    fun `corpus matches the Swift oracle byte for byte`() {
        val expected = """
«»|at=-|invalid
«   »|at=-|invalid
«75.2 kg»|at=-|weight kg=75.200000
«75.2 KG»|at=-|weight kg=75.200000
«75kg»|at=-|weight kg=75.000000
«180 lb»|at=-|weight kg=81.646627
«180lbs»|at=-|weight kg=81.646627
«weight 75»|at=-|weight kg=75.000000
«weight: 75»|at=-|weight kg=75.000000
«weigh 75.2 kg»|at=-|weight kg=75.200000
«kg 75»|at=-|weight kg=75.000000
«0 kg»|at=-|invalid
«-75 kg»|at=-|note=-75 kg
«75»|at=-|note=75
«weight»|at=-|note=weight
«kg»|at=-|note=kg
«coffee»|at=-|caffeine mg=-
«coffee 80mg»|at=-|caffeine mg=80.000000
«coffee 80 mg»|at=-|caffeine mg=80.000000
«coffee 650»|at=-|caffeine mg=-
«espresso»|at=-|caffeine mg=-
«green tea»|at=-|caffeine mg=-
«energy drink 100mg»|at=-|caffeine mg=100.000000
«pre-workout»|at=-|caffeine mg=-
«team meeting»|at=-|note=team meeting
«morning coffee run»|at=-|caffeine mg=-
«coffee.»|at=-|caffeine mg=-
«Tea!»|at=-|caffeine mg=-
«weight 75lb»|at=-|weight kg=34.019428
«pasta 650 kcal»|at=-|food name=pasta kcal=650.000000 meal=-
«pasta 650kcal»|at=-|food name=pasta kcal=650.000000 meal=-
«lunch pasta 650»|at=-|food name=pasta kcal=650.000000 meal=lunch
«lunch pasta 650 kcal»|at=-|food name=pasta kcal=650.000000 meal=lunch
«breakfast 600»|at=-|food name=breakfast kcal=600.000000 meal=breakfast
«dinner chicken and rice 800 kcal»|at=-|food name=chicken and rice kcal=800.000000 meal=dinner
«snack 200 kcal»|at=-|food name=snack kcal=200.000000 meal=snack
«snack»|at=-|note=snack
«650 kcal»|at=-|note=650 kcal
«0 kcal»|at=-|invalid
«kcal 300»|at=-|note=kcal 300
«tea and biscuits 300 kcal»|at=-|food name=tea and biscuits kcal=300.000000 meal=-
«café croissant 320 kcal»|at=-|food name=café croissant kcal=320.000000 meal=-
«ramen 500 kcal»|at=-|food name=ramen kcal=500.000000 meal=-
«coffee @16:30»|at=990|caffeine mg=-
«pasta 650 kcal @8:05»|at=485|food name=pasta kcal=650.000000 meal=-
«75.2 kg @7:30»|at=450|weight kg=75.200000
«bad day @18:00»|at=1080|note=bad day @18:00
«coffee @8»|at=-|caffeine mg=-
«@25:99»|at=-|note=@25:99
«had a rough night»|at=-|note=had a rough night
«WEIGHT 75.5KG»|at=-|weight kg=75.500000
        """.trimIndent()

        assertEquals(expected, corpus.joinToString("\n") { render(it) })
    }
}
