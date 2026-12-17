module("luci.controller.quickvlan", package.seeall)

function index()
    entry({"admin", "quickvlan"}, cbi("quickvlan"), _("الاعدادات السريعة"), 1).dependent = true
end
