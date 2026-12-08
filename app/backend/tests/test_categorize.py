from app.entries.categorize import infer_label, resolve

DEFAULTS = {
    "expense": ["Food", "Travel", "Shopping", "Bills", "Health", "Education", "Other"],
    "income": ["Salary", "Business Income", "Investment", "Other"],
}


def test_upi_merchants_are_recognised():
    assert infer_label("UPI/412345678901/SWIGGY/swiggy@icici/Payment") == "Food"
    assert infer_label("UPI-ZOMATO LTD-zomato@hdfcbank") == "Food"
    assert infer_label("POS 4321 BLINKIT GURGAON") == "Groceries"
    assert infer_label("UPI/UBER INDIA/uber.rides@axis") == "Travel"
    assert infer_label("NEFT SALARY ACME PVT LTD", "income") == "Salary"


def test_word_boundaries_avoid_false_matches():
    assert infer_label("COCA COLA BOTTLERS") != "Travel"   # 'ola' inside 'cola'
    assert infer_label("STEAMBOAT TRADERS") == "Other"


def test_resolve_maps_onto_user_categories():
    assert resolve("Other", "UPI/SWIGGY/xyz", "expense", DEFAULTS) == "Food"
    assert resolve("Food & Dining", "Some Cafe", "expense", DEFAULTS) == "Food"
    assert resolve("Transport", "", "expense", DEFAULTS) == "Travel"
    assert resolve("Utilities", "", "expense", DEFAULTS) == "Bills"
    assert resolve("Groceries", "ZEPTO", "expense", DEFAULTS) == "Food"  # no Groceries category -> Food
    assert resolve("Shopping", "", "expense", DEFAULTS) == "Shopping"
    assert resolve("Other", "RANDOM PERSON", "expense", DEFAULTS) == "Other"


def test_resolve_prefers_users_exact_category():
    cats = {"expense": ["Food Delivery", "Other"], "income": []}
    assert resolve("Food Delivery", "SWIGGY", "expense", cats) == "Food Delivery"


def test_resolve_without_other_leaves_blank_for_review():
    cats = {"expense": ["Food"], "income": []}
    assert resolve("Other", "UNKNOWN", "expense", cats) == ""
