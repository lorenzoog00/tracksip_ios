import SwiftUI

struct DrinkType: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var defaultVolumeMl: Double
    var defaultAbv: Double
    var caloriesPerServing: Double
    var isPreset: Bool
    var icon: String
    var colorHex: String?
    var defaultDrinkingDurationMinutes: Int? = nil

    // Typical time to finish one serving. Falls back to a per-icon heuristic so existing
    // user data without this field still gets a physically reasonable absorption curve.
    var effectiveDrinkingMinutes: Int {
        if let v = defaultDrinkingDurationMinutes, v > 0 { return v }
        switch icon {
        case "beer-outline", "beer":                          return 20
        case "wine", "wine-sharp", "champagne", "sparkles":   return 30
        case "flask", "flask-outline":                        return 1   // shots — gulped
        case "restaurant", "leaf", "water", "sunny", "snow":  return 25  // cocktails
        case "cup":                                          return 25
        default:                                              return 15
        }
    }

    var sfSymbol: String {
        switch icon {
        case "beer-outline", "beer":        return "mug.fill"
        case "wine", "wine-outline":        return "wineglass.fill"
        case "wine-sharp":                  return "wineglass"
        case "champagne", "sparkles":       return "sparkles"
        case "flask", "flask-outline":      return "flask.fill"
        case "restaurant":                  return "fork.knife"
        case "leaf":                        return "leaf.fill"
        case "water":                       return "drop.fill"
        case "snow":                        return "snowflake"
        case "sunny":                       return "sun.max.fill"
        case "cup":                         return "cup.and.saucer.fill"
        default:                            return "cup.and.saucer.fill"
        }
    }

    #if !os(watchOS)
    var color: Color {
        if let hex = colorHex { return Color(hex: hex) }
        switch icon {
        case "beer-outline", "beer":  return Color(hex: "#F0A830")
        case "wine":                  return Color(hex: "#C0392B")
        case "wine-sharp":            return Color(hex: "#ECF0F1")
        case "champagne", "sparkles": return Color(hex: "#F1C40F")
        default:                      return AppColors.accent
        }
    }
    #endif
}

extension DrinkType {
    static let presets: [DrinkType] = [
        DrinkType(id: "beer",        name: "Beer",        defaultVolumeMl: 355,  defaultAbv: 5.0,  caloriesPerServing: 153,  isPreset: true, icon: "beer-outline",   defaultDrinkingDurationMinutes: 20),
        DrinkType(id: "light-beer",  name: "Light Beer",  defaultVolumeMl: 355,  defaultAbv: 4.2,  caloriesPerServing: 103,  isPreset: true, icon: "beer-outline",   defaultDrinkingDurationMinutes: 20),
        DrinkType(id: "ipa",         name: "IPA",         defaultVolumeMl: 355,  defaultAbv: 6.5,  caloriesPerServing: 195,  isPreset: true, icon: "beer-outline",   defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "red-wine",    name: "Red Wine",    defaultVolumeMl: 150,  defaultAbv: 13.5, caloriesPerServing: 125,  isPreset: true, icon: "wine",           defaultDrinkingDurationMinutes: 30),
        DrinkType(id: "white-wine",  name: "White Wine",  defaultVolumeMl: 150,  defaultAbv: 12.0, caloriesPerServing: 121,  isPreset: true, icon: "wine-sharp",     defaultDrinkingDurationMinutes: 30),
        // 96 kcal was impossible: 150 ml at 12% is 14.2 g of ethanol, which is
        // 99 kcal before any sugar at all. Brut lands at about 120.
        DrinkType(id: "champagne",   name: "Champagne",   defaultVolumeMl: 150,  defaultAbv: 12.0, caloriesPerServing: 120,  isPreset: true, icon: "sparkles",       defaultDrinkingDurationMinutes: 30),
        DrinkType(id: "tequila",     name: "Tequila",     defaultVolumeMl: 44,   defaultAbv: 40.0, caloriesPerServing: 97,   isPreset: true, icon: "flask-outline",  defaultDrinkingDurationMinutes: 1),
        DrinkType(id: "vodka",       name: "Vodka",       defaultVolumeMl: 44,   defaultAbv: 40.0, caloriesPerServing: 97,   isPreset: true, icon: "flask-outline",  defaultDrinkingDurationMinutes: 1),
        DrinkType(id: "whiskey",     name: "Whiskey",     defaultVolumeMl: 44,   defaultAbv: 40.0, caloriesPerServing: 105,  isPreset: true, icon: "flask",          defaultDrinkingDurationMinutes: 5),
        DrinkType(id: "mezcal",      name: "Mezcal",      defaultVolumeMl: 44,   defaultAbv: 40.0, caloriesPerServing: 97,   isPreset: true, icon: "flask",          defaultDrinkingDurationMinutes: 1),
        DrinkType(id: "margarita",   name: "Margarita",   defaultVolumeMl: 240,  defaultAbv: 13.0, caloriesPerServing: 274,  isPreset: true, icon: "restaurant",     defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "mojito",      name: "Mojito",      defaultVolumeMl: 240,  defaultAbv: 10.0, caloriesPerServing: 217,  isPreset: true, icon: "leaf",           defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "gin-tonic",   name: "Gin & Tonic", defaultVolumeMl: 240,  defaultAbv: 9.0,  caloriesPerServing: 175,  isPreset: true, icon: "water",          defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "pina-colada", name: "Piña Colada", defaultVolumeMl: 240,  defaultAbv: 10.0, caloriesPerServing: 245,  isPreset: true, icon: "sunny",          defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "hard-seltzer",name: "Hard Seltzer", defaultVolumeMl: 355, defaultAbv: 5.0,  caloriesPerServing: 100,  isPreset: true, icon: "snow",           defaultDrinkingDurationMinutes: 20),
        DrinkType(id: "michelada",   name: "Michelada",   defaultVolumeMl: 355,  defaultAbv: 3.5,  caloriesPerServing: 160,  isPreset: true, icon: "beer-outline",   defaultDrinkingDurationMinutes: 30),
        // Popular in Mexico and missing until now, so every user had to build
        // them by hand. ABV is derived from the pour the recipes agree on
        // rather than taken from a recipe site's own claim: a Paloma's 2 oz of
        // 40% tequila is 24 ml of ethanol, and stating the finished volume with
        // ice is what makes volume × ABV come back to that. Difford's Guide
        // puts a Paloma at 9.63% and 168 kcal, which is where these land.
        DrinkType(id: "paloma",      name: "Paloma",      defaultVolumeMl: 240,  defaultAbv: 9.0,  caloriesPerServing: 170,  isPreset: true, icon: "water",          defaultDrinkingDurationMinutes: 25),
        // 2 oz Licor 43 at 31% over 2 oz espresso. Sweet liqueur, so the
        // calories sit above what the alcohol alone accounts for.
        DrinkType(id: "carajillo",   name: "Carajillo",   defaultVolumeMl: 150,  defaultAbv: 12.0, caloriesPerServing: 150,  isPreset: true, icon: "cup",            defaultDrinkingDurationMinutes: 15),
        // Served in a big clay cup: same tequila as a Paloma, far more juice
        // and soda around it, so it is weaker per ml and takes longer.
        DrinkType(id: "cantarito",   name: "Cantarito",   defaultVolumeMl: 350,  defaultAbv: 6.5,  caloriesPerServing: 240,  isPreset: true, icon: "sunny",          defaultDrinkingDurationMinutes: 30),
        DrinkType(id: "charro-negro", name: "Charro Negro", defaultVolumeMl: 240, defaultAbv: 9.5, caloriesPerServing: 180,  isPreset: true, icon: "water",          defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "rum-coke",    name: "Rum & Coke",  defaultVolumeMl: 240,  defaultAbv: 9.5,  caloriesPerServing: 180,  isPreset: true, icon: "water",          defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "vampiro",     name: "Vampiro",     defaultVolumeMl: 300,  defaultAbv: 8.0,  caloriesPerServing: 200,  isPreset: true, icon: "restaurant",     defaultDrinkingDurationMinutes: 30),
        // Fermented rather than distilled, so it sits near a beer: sources put
        // it at 4–6% and a commercial can declares 5%.
        DrinkType(id: "pulque",      name: "Pulque",      defaultVolumeMl: 300,  defaultAbv: 5.0,  caloriesPerServing: 140,  isPreset: true, icon: "leaf",           defaultDrinkingDurationMinutes: 30),

        // New drinks go below this line, never above it: the Watch shows the first
        // 16 drinks and the quick picks fall back to this order.
        // Same method as the Paloma: the alcohol comes from the standard pour, and
        // the volume is the finished drink with melted ice, so volume × ABV gives
        // that pour's ethanol back. Calories add up the ingredients from their
        // labels. Recipes are the IBA's unless a comment names another, and every
        // base spirit is taken at 40%.

        // Guinness Draught, the stout most bars pour: 125 kcal per 12 oz at 4.2%.
        DrinkType(id: "stout",                name: "Stout",                defaultVolumeMl: 355, defaultAbv: 4.2,  caloriesPerServing: 125, isPreset: true, icon: "beer-outline",  defaultDrinkingDurationMinutes: 25),
        // Sweetness swings cider most: a dry Spanish sidra lands near 140, a sweet
        // US one near 200 (USDA: 56 kcal per 100 g).
        DrinkType(id: "cider",                name: "Cider",                defaultVolumeMl: 355, defaultAbv: 5.0,  caloriesPerServing: 170, isPreset: true, icon: "beer-outline",  defaultDrinkingDurationMinutes: 20),
        // Spain's beer and lemon soda, half and half.
        DrinkType(id: "clara",                name: "Clara (Shandy)",       defaultVolumeMl: 330, defaultAbv: 2.5,  caloriesPerServing: 120, isPreset: true, icon: "beer-outline",  defaultDrinkingDurationMinutes: 20),
        // Mexico's 940 ml bottle, at Corona's 4.5% and 148 kcal per 355 ml.
        DrinkType(id: "caguama",              name: "Caguama",              defaultVolumeMl: 940, defaultAbv: 4.5,  caloriesPerServing: 390, isPreset: true, icon: "beer-outline",  defaultDrinkingDurationMinutes: 50),

        // USDA: rosé is 83 kcal per 100 g at about 12%.
        DrinkType(id: "rose-wine",            name: "Rosé Wine",            defaultVolumeMl: 150, defaultAbv: 12.0, caloriesPerServing: 125, isPreset: true, icon: "wine",          defaultDrinkingDurationMinutes: 30),
        // Prosecco is mostly Extra Dry at 11%, cava Brut at 11.5%. The alcohol is
        // most of the calories; the sugar adds a few.
        DrinkType(id: "prosecco",             name: "Prosecco",             defaultVolumeMl: 150, defaultAbv: 11.0, caloriesPerServing: 105, isPreset: true, icon: "sparkles",      defaultDrinkingDurationMinutes: 30),
        DrinkType(id: "cava",                 name: "Cava",                 defaultVolumeMl: 150, defaultAbv: 11.5, caloriesPerServing: 110, isPreset: true, icon: "sparkles",      defaultDrinkingDurationMinutes: 30),
        // One 180 ml tokkuri at 15%: 21 g of ethanol (149 kcal) plus the rice sugars.
        DrinkType(id: "sake",                 name: "Sake",                 defaultVolumeMl: 180, defaultAbv: 15.0, caloriesPerServing: 190, isPreset: true, icon: "wine-sharp",    defaultDrinkingDurationMinutes: 30),

        // Restaurant sangria: wine with a splash of brandy, juice and soda over ice.
        // USDA has red sangria at 85 kcal per 100 g and about 10%; bottled Spanish
        // ones are 7%.
        DrinkType(id: "sangria",              name: "Sangria",              defaultVolumeMl: 250, defaultAbv: 8.5,  caloriesPerServing: 185, isPreset: true, icon: "wine",          defaultDrinkingDurationMinutes: 30),
        // Red wine and lemon soda (tinto de verano) or cola (calimocho), half and
        // half over ice.
        DrinkType(id: "tinto-de-verano",      name: "Tinto de Verano",      defaultVolumeMl: 250, defaultAbv: 6.0,  caloriesPerServing: 125, isPreset: true, icon: "wine",          defaultDrinkingDurationMinutes: 30),
        DrinkType(id: "calimocho",            name: "Calimocho",            defaultVolumeMl: 250, defaultAbv: 6.0,  caloriesPerServing: 140, isPreset: true, icon: "wine",          defaultDrinkingDurationMinutes: 30),
        // Mexico's wine punch: red wine, fruit and lemon-lime soda over ice.
        DrinkType(id: "clericot",             name: "Clericot",             defaultVolumeMl: 250, defaultAbv: 6.5,  caloriesPerServing: 140, isPreset: true, icon: "wine",          defaultDrinkingDurationMinutes: 30),
        // 75 ml orange juice and 75 ml prosecco; 100 ml prosecco and 50 ml white
        // peach purée.
        DrinkType(id: "mimosa",               name: "Mimosa",               defaultVolumeMl: 150, defaultAbv: 5.5,  caloriesPerServing: 85,  isPreset: true, icon: "champagne",     defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "bellini",              name: "Bellini",              defaultVolumeMl: 150, defaultAbv: 7.5,  caloriesPerServing: 105, isPreset: true, icon: "champagne",     defaultDrinkingDurationMinutes: 25),

        // Red vermouth on the rocks, as Spain drinks it. Martini Rosso declares 15%
        // and 145 kcal per 100 ml. The name carries "Vermut" so a search finds it.
        DrinkType(id: "vermouth",             name: "Vermouth (Vermut)",    defaultVolumeMl: 100, defaultAbv: 15.0, caloriesPerServing: 145, isPreset: true, icon: "wine",          defaultDrinkingDurationMinutes: 20),
        // 90 ml prosecco, 60 ml Aperol (11%, 159 kcal per 100 ml) and soda.
        DrinkType(id: "aperol-spritz",        name: "Aperol Spritz",        defaultVolumeMl: 200, defaultAbv: 8.3,  caloriesPerServing: 160, isPreset: true, icon: "sunny",         defaultDrinkingDurationMinutes: 25),
        // 90 ml prosecco, 30 ml elderflower liqueur (St-Germain: 20%, 250 kcal per
        // 100 ml) and soda. The South Tyrol original uses syrup and lands close.
        DrinkType(id: "hugo-spritz",          name: "Hugo Spritz",          defaultVolumeMl: 200, defaultAbv: 8.0,  caloriesPerServing: 140, isPreset: true, icon: "leaf",          defaultDrinkingDurationMinutes: 25),
        // The Aperol Spritz with Campari instead. Campari is 25%, so the same glass
        // carries half as much alcohol again.
        DrinkType(id: "campari-spritz",       name: "Campari Spritz",       defaultVolumeMl: 200, defaultAbv: 12.5, caloriesPerServing: 205, isPreset: true, icon: "sunny",         defaultDrinkingDurationMinutes: 25),
        // Difford's Guide: 75 ml prosecco, 50 ml limoncello and 30 ml soda.
        DrinkType(id: "limoncello-spritz",    name: "Limoncello Spritz",    defaultVolumeMl: 200, defaultAbv: 11.5, caloriesPerServing: 195, isPreset: true, icon: "sunny",         defaultDrinkingDurationMinutes: 25),
        // 30 ml each of gin, Campari and red vermouth, stirred over ice.
        DrinkType(id: "negroni",              name: "Negroni",              defaultVolumeMl: 120, defaultAbv: 20.0, caloriesPerServing: 180, isPreset: true, icon: "restaurant",    defaultDrinkingDurationMinutes: 25),
        // 30 ml each of Campari and red vermouth, topped with soda.
        DrinkType(id: "americano",            name: "Americano",            defaultVolumeMl: 150, defaultAbv: 8.0,  caloriesPerServing: 115, isPreset: true, icon: "water",         defaultDrinkingDurationMinutes: 25),
        // 50 ml Campari (about 240 kcal per 100 ml) and 100 ml soda.
        DrinkType(id: "campari-soda",         name: "Campari Soda",         defaultVolumeMl: 170, defaultAbv: 7.5,  caloriesPerServing: 120, isPreset: true, icon: "water",         defaultDrinkingDurationMinutes: 25),

        // The same 44 ml pour as the spirits above. Sipped ones get five minutes,
        // as whiskey does, and shots get one.
        DrinkType(id: "gin",                  name: "Gin",                  defaultVolumeMl: 44,  defaultAbv: 40.0, caloriesPerServing: 97,  isPreset: true, icon: "flask-outline", defaultDrinkingDurationMinutes: 1),
        DrinkType(id: "rum",                  name: "Rum",                  defaultVolumeMl: 44,  defaultAbv: 40.0, caloriesPerServing: 97,  isPreset: true, icon: "flask-outline", defaultDrinkingDurationMinutes: 1),
        DrinkType(id: "brandy",               name: "Brandy / Cognac",      defaultVolumeMl: 44,  defaultAbv: 40.0, caloriesPerServing: 97,  isPreset: true, icon: "flask",         defaultDrinkingDurationMinutes: 5),
        DrinkType(id: "raicilla",             name: "Raicilla",             defaultVolumeMl: 44,  defaultAbv: 40.0, caloriesPerServing: 97,  isPreset: true, icon: "flask",         defaultDrinkingDurationMinutes: 5),
        DrinkType(id: "bacanora",             name: "Bacanora",             defaultVolumeMl: 44,  defaultAbv: 40.0, caloriesPerServing: 97,  isPreset: true, icon: "flask",         defaultDrinkingDurationMinutes: 5),
        DrinkType(id: "sotol",                name: "Sotol",                defaultVolumeMl: 44,  defaultAbv: 40.0, caloriesPerServing: 97,  isPreset: true, icon: "flask",         defaultDrinkingDurationMinutes: 5),
        // A 50 ml soju glass. Chamisul Fresh, the usual bottle, is 16%.
        DrinkType(id: "soju",                 name: "Soju",                 defaultVolumeMl: 50,  defaultAbv: 16.0, caloriesPerServing: 48,  isPreset: true, icon: "flask-outline", defaultDrinkingDurationMinutes: 1),
        // Liqueurs carry sugar on top of their alcohol, so these take the labels'
        // energy per 100 ml: Jägermeister 250 kcal, Licor 43 334, limoncello 285,
        // Baileys 314. Baileys' own serve is 50 ml.
        DrinkType(id: "jagermeister",         name: "Jägermeister",         defaultVolumeMl: 44,  defaultAbv: 35.0, caloriesPerServing: 110, isPreset: true, icon: "flask-outline", defaultDrinkingDurationMinutes: 1),
        DrinkType(id: "licor-43",             name: "Licor 43",             defaultVolumeMl: 44,  defaultAbv: 31.0, caloriesPerServing: 147, isPreset: true, icon: "flask-outline", defaultDrinkingDurationMinutes: 1),
        DrinkType(id: "limoncello",           name: "Limoncello",           defaultVolumeMl: 44,  defaultAbv: 30.0, caloriesPerServing: 125, isPreset: true, icon: "flask",         defaultDrinkingDurationMinutes: 5),
        DrinkType(id: "baileys",              name: "Baileys",              defaultVolumeMl: 50,  defaultAbv: 17.0, caloriesPerServing: 157, isPreset: true, icon: "flask",         defaultDrinkingDurationMinutes: 5),

        // Difford's Guide: 45 ml mezcal, 22.5 ml triple sec, lime, orange juice and
        // agave syrup.
        DrinkType(id: "mezcalita",            name: "Mezcalita",            defaultVolumeMl: 145, defaultAbv: 18.5, caloriesPerServing: 205, isPreset: true, icon: "restaurant",    defaultDrinkingDurationMinutes: 25),
        // 60 ml tequila, lime and cola with a salted rim, served tall.
        DrinkType(id: "batanga",              name: "Batanga",              defaultVolumeMl: 250, defaultAbv: 9.5,  caloriesPerServing: 200, isPreset: true, icon: "water",         defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "tequila-sunrise",      name: "Tequila Sunrise",      defaultVolumeMl: 190, defaultAbv: 9.5,  caloriesPerServing: 180, isPreset: true, icon: "sunny",         defaultDrinkingDurationMinutes: 25),
        // Poured like the Rum & Coke: about 60 ml of spirit in a tall glass.
        DrinkType(id: "screwdriver",          name: "Screwdriver",          defaultVolumeMl: 240, defaultAbv: 10.0, caloriesPerServing: 200, isPreset: true, icon: "sunny",         defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "whiskey-coke",         name: "Whiskey & Coke",       defaultVolumeMl: 240, defaultAbv: 9.5,  caloriesPerServing: 180, isPreset: true, icon: "water",         defaultDrinkingDurationMinutes: 25),
        // Difford's Guide: 45 ml Fernet-Branca (39%, 230 kcal per 100 ml) and
        // 135 ml cola.
        DrinkType(id: "fernet-coke",          name: "Fernet & Coke",        defaultVolumeMl: 200, defaultAbv: 8.8,  caloriesPerServing: 160, isPreset: true, icon: "water",         defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "moscow-mule",          name: "Moscow Mule",          defaultVolumeMl: 200, defaultAbv: 9.0,  caloriesPerServing: 150, isPreset: true, icon: "water",         defaultDrinkingDurationMinutes: 25),
        // 15 ml each of four spirits and Cointreau: 30 ml of ethanol, the same as
        // USDA's version carries.
        DrinkType(id: "long-island-iced-tea", name: "Long Island Iced Tea", defaultVolumeMl: 220, defaultAbv: 13.5, caloriesPerServing: 280, isPreset: true, icon: "cup",           defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "daiquiri",             name: "Daiquiri",             defaultVolumeMl: 110, defaultAbv: 22.0, caloriesPerServing: 180, isPreset: true, icon: "restaurant",    defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "caipirinha",           name: "Caipirinha",           defaultVolumeMl: 140, defaultAbv: 17.0, caloriesPerServing: 205, isPreset: true, icon: "leaf",          defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "whiskey-sour",         name: "Whiskey Sour",         defaultVolumeMl: 130, defaultAbv: 14.0, caloriesPerServing: 160, isPreset: true, icon: "restaurant",    defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "pisco-sour",           name: "Pisco Sour",           defaultVolumeMl: 170, defaultAbv: 14.0, caloriesPerServing: 200, isPreset: true, icon: "restaurant",    defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "cosmopolitan",         name: "Cosmopolitan",         defaultVolumeMl: 125, defaultAbv: 17.5, caloriesPerServing: 155, isPreset: true, icon: "restaurant",    defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "sex-on-the-beach",     name: "Sex on the Beach",     defaultVolumeMl: 170, defaultAbv: 11.5, caloriesPerServing: 175, isPreset: true, icon: "sunny",         defaultDrinkingDurationMinutes: 25),
        // Difford's Guide pours 60 ml of whiskey in both; the IBA's are smaller.
        DrinkType(id: "old-fashioned",        name: "Old Fashioned",        defaultVolumeMl: 100, defaultAbv: 25.0, caloriesPerServing: 160, isPreset: true, icon: "restaurant",    defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "manhattan",            name: "Manhattan",            defaultVolumeMl: 115, defaultAbv: 25.0, caloriesPerServing: 175, isPreset: true, icon: "restaurant",    defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "dry-martini",          name: "Dry Martini",          defaultVolumeMl: 90,  defaultAbv: 28.5, caloriesPerServing: 145, isPreset: true, icon: "restaurant",    defaultDrinkingDurationMinutes: 25),
        // Coffee liqueur at 20%, Kahlúa's US strength (Europe's is 16%).
        DrinkType(id: "espresso-martini",     name: "Espresso Martini",     defaultVolumeMl: 150, defaultAbv: 17.5, caloriesPerServing: 215, isPreset: true, icon: "cup",           defaultDrinkingDurationMinutes: 25),
        // The IBA's Black Russian (50 ml vodka, 20 ml coffee liqueur) with 30 ml
        // of cream on top.
        DrinkType(id: "white-russian",        name: "White Russian",        defaultVolumeMl: 120, defaultAbv: 20.0, caloriesPerServing: 265, isPreset: true, icon: "cup",           defaultDrinkingDurationMinutes: 25),
        DrinkType(id: "bloody-mary",          name: "Bloody Mary",          defaultVolumeMl: 180, defaultAbv: 10.0, caloriesPerServing: 120, isPreset: true, icon: "restaurant",    defaultDrinkingDurationMinutes: 25),
    ]

    static func mergedWith(custom: [DrinkType]) -> [DrinkType] {
        var result = presets
        for c in custom {
            if let idx = result.firstIndex(where: { $0.id == c.id }) {
                result[idx] = c
            } else {
                result.append(c)
            }
        }
        return result
    }
}

extension DrinkType {
    var drinkCategory: String {
        switch icon {
        case "beer-outline", "beer", "snow": return "beer"
        case "wine", "wine-sharp", "champagne", "sparkles": return "wine"
        case "flask", "flask-outline":
            // Mexico's sipping spirits sit with tequila and mezcal. Sotol is made
            // from Dasylirion rather than agave, but it is sold and drunk with them.
            switch id {
            case "tequila", "mezcal", "raicilla", "bacanora", "sotol": return "agave"
            default: return "spirits"
            }
        default: return "cocktails"
        }
    }
}

// MARK: - Serving sizes (dose fidelity)

struct ServingSizeOption: Identifiable, Hashable {
    let label: String
    let volumeMl: Double
    var id: String { label }
}

extension DrinkType {
    // caloriesPerServing describes one pour at defaultVolumeMl, so a larger or smaller
    // serving has to scale with it — otherwise a pint counts the calories of a bottle.
    func calories(volumeMl: Double, quantity: Int) -> Double {
        guard defaultVolumeMl > 0 else { return caloriesPerServing * Double(quantity) }
        return caloriesPerServing * (volumeMl / defaultVolumeMl) * Double(quantity)
    }
}

extension DrinkType {
    /// Minutes one logged drink usually takes, for the drink's timer. `effectiveDrinkingMinutes`
    /// is for the usual serving, so the size it was logged at scales it, and so does how many:
    /// with a 355 mL beer at 20 minutes, a litre is 56. `volumeMl` nil is the usual serving.
    /// The BAC curve stays on the usual serving's time (`integrateBAC`): longer ones there
    /// would read a litre drunk fast too low, and count pints half an hour apart as gulped.
    func drinkingMinutes(volumeMl: Double?, quantity: Int) -> Double {
        let usual = Double(effectiveDrinkingMinutes) * Double(max(1, quantity))
        guard let volumeMl, volumeMl > 0, defaultVolumeMl > 0 else { return usual }
        return usual * volumeMl / defaultVolumeMl
    }
}

extension DrinkType {
    var servingSizeOptions: [ServingSizeOption] {
        let categoryLarge: Double = switch drinkCategory {
        case "spirits", "agave": 88
        case "wine": 250
        case "beer": 568
        default: 360
        }
        // Custom drinks can already be larger than the category's usual large pour, and
        // a short drink would triple under it (a 360 mL Negroni is three Negronis): then
        // Large is half as much again, so it is never more than twice the standard.
        let largeVolume = categoryLarge > defaultVolumeMl && categoryLarge <= defaultVolumeMl * 2
            ? categoryLarge : (defaultVolumeMl * 1.5).rounded(.up)
        return [.init(label: "Standard", volumeMl: defaultVolumeMl),
                .init(label: "Large", volumeMl: largeVolume)]
    }
}
