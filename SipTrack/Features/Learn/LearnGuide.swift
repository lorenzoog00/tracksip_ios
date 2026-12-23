import SwiftUI

extension LearnContent.Model {
    /// The guide as the app ships it: the stages of `IntoxicationStage` and the topics.
    static let guide = LearnContent.Model(stages: IntoxicationStage.all.map(stage), topics: [
        Topic(
            title: String(localized: "What is BAC?"), summary: String(localized: "Blood alcohol, in grams per 100 mL"), systemImage: "drop.fill", tint: DSColor.accent,
            body: String(localized: "Blood Alcohol Concentration (BAC) measures the percentage of alcohol by weight in your bloodstream. A BAC of 0.08% means there are 0.08 grams of alcohol per 100 mL of blood.\n\nAlcohol enters the bloodstream through the stomach and small intestine. Peak BAC typically occurs 30–90 minutes after drinking, depending on whether you've eaten and how quickly you drank."),
            sources: [source("NIAAA", "https://www.niaaa.nih.gov/publications/brochures-and-fact-sheets/drinking-levels-defined"), source("CDC", "https://www.cdc.gov/alcohol/fact-sheets/alcohol-use.htm")]
        ),
        Topic(
            title: String(localized: "How Tracksip estimates it"), summary: String(localized: "The Widmark formula, refined"), systemImage: "function", tint: DSColor.accent,
            body: String(localized: "Tracksip uses the Widmark framework — the forensic standard since 1932 — extended with modern pharmacokinetic refinements that improve accuracy over a vanilla Widmark calculator.\n\nThe baseline equation:\n\nBAC = (A ÷ (W × r)) − (β × t)\n\n• A — grams of pure alcohol consumed (volume × ABV × 0.789)\n• W — body weight in kilograms\n• r — distribution ratio (how much body water the alcohol spreads through)\n• β — elimination rate (how fast your liver clears alcohol)\n• t — hours since drinking started\n\nWhat Tracksip adds on top of the textbook formula:\n\n1. Watson 1980 total-body-water individualisation of r when you've entered your height and birth year. This is more accurate than the population constants 0.68 (men) / 0.55 (women) for people outside the average BMI.\n\n2. Sex-specific β — women clear alcohol about 14% faster than men in the elimination phase (0.0157 vs 0.0138 BAC% / h), measured directly in modern breath-alcohol studies.\n\n3. First-order absorption — alcohol doesn't appear in your blood instantly. Tracksip models the rising curve with an absorption rate constant kA that depends on what's in your stomach.\n\n4. First-pass metabolism — when you eat with alcohol, gastric alcohol dehydrogenase oxidises part of the dose before it reaches your bloodstream. Tracksip subtracts this fraction (10% for a snack, 20% for a full meal, halved for women who have less gastric ADH).\n\n5. Age correction — β decreases about 5% per decade after 60."),
            sources: [
                source("Widmark 1932", "https://pubmed.ncbi.nlm.nih.gov/"),
                source("Searle 2015", "https://pmc.ncbi.nlm.nih.gov/articles/PMC4361698/"),
                source("JAAPL Forensic 2017", "https://jaapl.org/content/45/4/429"),
                source("Maskell 2022", "https://onlinelibrary.wiley.com/doi/10.1111/1556-4029.14859"),
            ]
        ),
        Topic(
            title: String(localized: "Why food matters"), summary: String(localized: "First-pass metabolism"), systemImage: "fork.knife",
            body: String(localized: "Food doesn't just \"slow alcohol down\" — it removes some of it before it reaches your blood at all.\n\nGastric emptying is the single most important factor controlling alcohol absorption. When your stomach is empty, alcohol passes into the small intestine within minutes and is absorbed quickly. When you've eaten, food slows gastric emptying — and while alcohol sits in the stomach, gastric alcohol dehydrogenase (an enzyme in your stomach lining) metabolises a portion of it. This is called first-pass metabolism (FPM).\n\nTracksip models three states:\n\n• Empty stomach → absorption half-life ≈ 7 min, 0% FPM, peak BAC reached in 30–60 min.\n• Snack → absorption half-life ≈ 14 min, ~10% FPM, peak reached in 60–90 min.\n• Full meal → absorption half-life ≈ 28 min, ~20% FPM, peak reached in 90–180 min.\n\nA classic FDA \"light breakfast\" reduces the area under the BAC curve by about 36%. A heavy meal reduces it even more. Tracksip accounts for the meal you logged at the start of the night and updates the model every time you add a new food entry — the slowest-absorption / highest-FPM effect still in your stomach wins.\n\nThe stomach effect decays linearly back to \"empty\" over about 150 minutes."),
            sources: [
                source("Jones 1996 FPM", "https://pmc.ncbi.nlm.nih.gov/articles/PMC1727307/"),
                source("Frezza NEJM 1990", "https://www.nejm.org/doi/full/10.1056/NEJM199001113220205"),
                source("Norberg PK 2003", "https://link.springer.com/article/10.2165/00003088-198713050-00001"),
            ]
        ),
        Topic(
            title: String(localized: "Why sex changes the math"), summary: String(localized: "Body water and stomach enzymes"), systemImage: "person.2.fill",
            body: String(localized: "Two physiological differences drive the male/female BAC gap, and Tracksip accounts for both:\n\n1. Lower total body water. At the same weight, women have ~10% less total body water than men because of higher body-fat percentage. Alcohol distributes into water, so the same dose reaches a higher concentration. This is the classic Widmark r difference: ~0.68 for men vs ~0.55 for women.\n\n2. Lower gastric alcohol dehydrogenase. Women's stomachs have about 25% less ADH activity (Frezza, NEJM 1990). That means less first-pass metabolism — more of each drink reaches the bloodstream. Tracksip reduces the FPM term for women accordingly.\n\nCounterintuitively, women also eliminate alcohol slightly faster in the post-peak phase: 0.0157 vs 0.0138 BAC%/h in recent breath-alcohol studies. But the higher peak more than offsets the faster clearance — same dose, same weight, women hit a higher peak BAC and stay above the legal limit longer."),
            sources: [
                source("Frezza NEJM 1990", "https://www.nejm.org/doi/full/10.1056/NEJM199001113220205"),
                source("Bissinger 2020", "https://pmc.ncbi.nlm.nih.gov/articles/PMC7518982/"),
            ]
        ),
        Topic(
            title: String(localized: "Uncertainty"), summary: String(localized: "What the number doesn't tell you"), systemImage: "chart.bar.fill",
            body: String(localized: "No BAC calculator can output a single precise number. Searle (2015) showed the combined coefficient of variation on a Widmark estimate is around 20% — meaning a calculated 0.080% BAC could realistically be anywhere from 0.064% to 0.096%.\n\nThe sources of uncertainty:\n\n• Drink volume and actual ABV (cocktails are notoriously variable).\n• Individual variation in body composition (r factor SD ≈ ±0.085 L/kg).\n• Individual variation in elimination rate (β SD ≈ ±0.003 BAC%/h; up to ±50% in chronic drinkers).\n• How quickly food and drink left your stomach.\n• Whether you're naïve or a regular drinker (enzyme induction).\n\nIn naturalistic comparisons against measured breathalyser BAC, even the best published eBAC formulas only achieve R² ≈ 0.55. Tracksip will sometimes overestimate, sometimes underestimate.\n\nRule of thumb: if the app says you're at 0.07%, treat it as \"probably between 0.055 and 0.085\". Never use it as a green light to drive close to the legal limit."),
            sources: [
                source("Searle 2015", "https://pmc.ncbi.nlm.nih.gov/articles/PMC4361698/"),
                source("Hustad & Carey 2005", "https://pubmed.ncbi.nlm.nih.gov/15830913/"),
            ]
        ),
        Topic(
            title: String(localized: "Does water lower BAC?"), summary: String(localized: "Short answer: no"), systemImage: "drop.degreesign", tint: DSColor.water,
            body: String(localized: "Short answer: no.\n\nWater intake does not pharmacokinetically reduce blood alcohol concentration. Your liver clears ethanol at a roughly fixed rate regardless of how much water you drink. Tracksip does not apply any BAC reduction for water consumption — that would be unscientific.\n\nWhat water does help with:\n\n• Pace. Alternating water with drinks slows down how fast you order the next alcoholic drink, which directly lowers peak BAC.\n• Hangover symptoms. Dehydration accounts for a portion of next-morning misery (headache, dry mouth, fatigue). Water doesn't \"cure\" hangover but it reduces the dehydration component.\n• Hydration coaching. Tracksip tracks your water-to-drinks ratio for healthy-pacing feedback — but the BAC number itself is independent.\n\nIf you've seen apps that lower the BAC reading when you drink water, that's marketing, not pharmacology."),
            sources: [
                source("Jones Pharmacokinetics", "https://link.springer.com/article/10.2165/00003088-198713050-00001"),
                source("CDC Alcohol Facts", "https://www.cdc.gov/alcohol/fact-sheets/alcohol-use.htm"),
            ]
        ),
        Topic(
            title: String(localized: "Your drinking pace"), summary: String(localized: "How sipping time shapes the curve"), systemImage: "timer",
            body: String(localized: "Nobody finishes a beer in one second. Tracksip knows that — so when you log a drink, it treats the moment you tap \"add\" as when you started drinking it, not when you finished.\n\nEach drink type has a built-in sipping time based on how people actually consume it:\n\n• Beer / hard seltzer — ~20 minutes\n• IPA — ~25 minutes\n• Wine / champagne — ~30 minutes\n• Cocktails — ~25 minutes\n• Shots (tequila, vodka, mezcal) — ~1 minute\n• Whiskey — ~5 minutes\n\nDuring that window, your BAC rises gradually as your body absorbs the alcohol. Log your next drink before the window is up and Tracksip uses the gap between drinks as the duration instead — your next tap is the signal that the previous drink is done.\n\nYou can change any drink's estimated sipping time in your profile. Everyone drinks at their own pace, and the number you set is what the model uses."),
            sources: [
                source("Jones 1996 — Pharmacokinetics of ethanol", "https://pmc.ncbi.nlm.nih.gov/articles/PMC1727307/"),
                source("Norberg 2003 — Clinical pharmacokinetics of alcohol", "https://link.springer.com/article/10.2165/00003088-198713050-00001"),
                source("Searle 2015 — Widmark model accuracy", "https://pmc.ncbi.nlm.nih.gov/articles/PMC4361698/"),
            ]
        ),
        Topic(
            title: String(localized: "Legal limits"), summary: String(localized: "Driving limits around the world"), systemImage: "car.fill",
            body: String(localized: "Most countries set the legal driving limit at 0.05–0.08% BAC. The US, Canada, and UK use 0.08%. Most of Europe and Australia use 0.05%. Some countries (Sweden, Norway, Japan) use 0.02% — effectively zero tolerance.\n\nThese limits exist because research consistently shows that driving ability begins to degrade at even low BAC levels. At 0.05%, reaction time and steering control are measurably impaired even if you feel fine."),
            sources: [source("NHTSA", "https://www.nhtsa.gov/risky-driving/drunk-driving"), source("WHO Road Safety", "https://www.who.int/publications/i/item/9789241564397")]
        ),
        Topic(
            title: String(localized: "What else affects BAC"), summary: String(localized: "Weight, food, pace, medication"), systemImage: "slider.horizontal.3",
            body: String(localized: "Many variables influence your BAC beyond just the number of drinks:\n\n• Body weight — more mass dilutes alcohol in a larger volume of water\n• Biological sex — women typically reach higher BAC from the same amount\n• Food — a full stomach slows alcohol absorption significantly (peak BAC can drop 30–50%)\n• Rate of drinking — faster consumption overwhelms your liver's elimination rate\n• Hydration — dehydration doesn't raise your BAC but intensifies the physical effects\n• Medications — many common drugs interact with alcohol; always check with your doctor\n• Fatigue — a tired body feels the effects more intensely at any BAC level"),
            sources: [source("NIAAA", "https://www.niaaa.nih.gov/alcohols-effects-health/alcohol-topics/alcohol-facts-and-statistics"), source("Mayo Clinic", "https://www.mayoclinic.org/healthy-lifestyle/nutrition-and-healthy-eating/in-depth/alcohol/art-20044551")]
        ),
        Topic(
            title: String(localized: "Low-risk drinking"), summary: String(localized: "The NIAAA and WHO guidelines"), systemImage: "heart.fill",
            body: String(localized: "The NIAAA defines low-risk drinking as:\n\n• No more than 4 drinks on any single day\n• No more than 14 drinks per week (men)\n• No more than 3 drinks on any single day\n• No more than 7 drinks per week (women)\n\nThe WHO states there is no safe level of alcohol consumption for health — any amount carries some risk. Lower is always better. These guidelines describe thresholds where risk of alcohol-related harm is statistically low, not zero.\n\nIf you're pregnant, on medications, have a family history of addiction, or have a liver condition, even small amounts may be inadvisable."),
            sources: [
                source("NIAAA Guidelines", "https://www.rethinkingdrinking.niaaa.nih.gov/How-much-is-too-much/Is-your-drinking-pattern-risky/Whats-Low-Risk-Drinking.aspx"),
                source("WHO Alcohol", "https://www.who.int/news-room/fact-sheets/detail/alcohol"),
            ]
        ),
        Topic(
            title: String(localized: "Long-term effects"), summary: String(localized: "Of regular heavy drinking"), systemImage: "waveform.path.ecg",
            body: String(localized: "Regular heavy drinking affects multiple organ systems:\n\n• Liver — fatty liver, hepatitis, cirrhosis\n• Brain — memory impairment, reduced grey matter volume over years\n• Cardiovascular — increased blood pressure, irregular heartbeat, cardiomyopathy\n• Cancer risk — alcohol is classified as a Group 1 carcinogen by the IARC, linked to cancers of the mouth, throat, esophagus, liver, colon, and breast\n• Mental health — alcohol is a depressant that worsens anxiety and depression over time, even if it feels calming short-term\n\nTracksip is designed to help you stay aware of your patterns — not to enable unsafe drinking."),
            sources: [
                source("IARC Monographs", "https://monographs.iarc.who.int/"),
                source("CDC Long-term", "https://www.cdc.gov/alcohol/fact-sheets/alcohol-use.htm"),
                source("NIAAA Health", "https://www.niaaa.nih.gov/alcohols-effects-health/alcohols-effects-body"),
            ]
        ),
    ])

    /// A stage as the guide lists it: "0.08–0.15%".
    static func stage(_ stage: IntoxicationStage) -> Stage {
        Stage(name: stage.name, range: BACFormat.text(stage.minBAC, .limit) + "–" + BACFormat.percent(stage.maxBAC, .limit),
              blurb: stage.blurb, color: stage.color)
    }

    private static func source(_ title: String, _ link: String) -> Source {
        Source(title: title, url: URL(string: link)!)
    }
}
