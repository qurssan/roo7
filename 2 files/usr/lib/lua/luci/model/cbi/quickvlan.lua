local uci = require("luci.model.uci").cursor()
local sys = require("luci.sys")
local http = require("luci.http")
local dispatcher = require("luci.dispatcher")

local function log_write(path,...)
    local f = io.open(path, "a")
    if not f then return end
    for i = 1, select("#",...) do
        f:write(tostring(select(i,...)))
 
       if i < select("#",...) then f:write(" ") end
    end
    f:write("\n")
    f:close()
end

local m = Map("quickvlan", "الإعدادات السريعة", "يمكنك من هنا القيام بإعدادات سريعة للأكسس بوينت")

if http.formvalue("applied") == "1" then
    m.message = "✅ تم تطبيق إعدادات VLAN بنجاح"
end
-- تطبيق مباشر عند الضغط على Save & Apply بدون صفحة Rollback
m.apply_on_parse = true


local s = m:section(NamedSection, "settings", "settings", "")
s.addremove = false
s.anonymous = false

-- نوع الإعداد
local mode = s:option(ListValue, "mode", "نوع الإعداد")
mode:value("ap_novlan", "اكسس بوينت")
mode:value("ap_vlan", "اكسس بوينت مع الفيلان")
mode:value("ap_wds", "اكسس بوينت WDS مرسل ")
mode:value("ap_wds_vlan", "اكسس بوينت WDS مرسل مع الفيلان")
mode:value("ap_wds_r", "اكسس بوينت WDS مستلم")
mode:value("ap_wds_vlan_r", "اكسس بوينت WDS مستلم مع الفيلان")
mode:value("ap_mesh", "اكسس بوينت + Mesh ")
mode:value("ap_mesh_vlan", "اكسس بوينت + Mesh مع VLAN ")
mode.default = "ap_novlan"

-- الحقول
local o_vlan   = s:option(Value, "vlan", " رقم الفيلان VLAN ID")
o_vlan.datatype = "range(1, 4094)" -- [10]
o_vlan.placeholder = "مثال: 100" 
local o_wds_s  = s:option(Value, "wds_send", "wds اسم المرسل")
local o_wds_r  = s:option(Value, "wds_recive", "wds اسم المستلم")
local o_ssid2  = s:option(Value, "ssid_2g", "اسم البث 2GHz")
local o_ssid5  = s:option(Value, "ssid_5g", "اسم البث 5GHz")
local o_lanip  = s:option(Value, "lan_ip", "ايبي الاكسس LAN IP")
o_lanip.datatype = "ip4addr" -- [10]
local o_mask   = s:option(Value, "netmask", "قناع الشبكة Netmask")
o_mask.datatype = "ip4addr" -- [10]
local o_gw     = s:option(Value, "gateway", "البوابة Gateway")
o_gw.datatype = "ip4addr" -- [10]
-- حقول Mesh
local o_meshid   = s:option(Value, "mesh_id", "Mesh ID (802.11s)")
local o_meshkey 
 = s:option(Value, "mesh_key", "Mesh Key (SAE اختياري)")

local o_meshrad  = s:option(ListValue, "mesh_radio", "الراديو المستخدم للـMesh")
o_meshrad:value("radio0", " ( 2.4GHz )")
o_meshrad:value("radio1", " ( 5GHz )")
o_meshrad.default = "radio1"

-- إظهارها حسب النمط
o_meshid:depends("mode", "ap_mesh")
o_meshkey:depends("mode", "ap_mesh")
o_meshrad:depends("mode", "ap_mesh")

o_meshid:depends("mode", "ap_mesh_vlan")
o_meshkey:depends("mode", "ap_mesh_vlan")
o_meshrad:depends("mode", "ap_mesh_vlan")
o_vlan:depends("mode", "ap_mesh_vlan")
o_vlan:depends("mode", "ap_wds_vlan_r")

-- إخفاء/إظهار VLAN ID + wdsبحسب النوع
o_vlan:depends("mode", "ap_vlan")
o_vlan:depends("mode", "ap_wds_vlan")
o_wds_s:depends("mode", "ap_wds_vlan")
o_wds_s:depends("mode", "ap_wds")
o_wds_r:depends("mode", "ap_wds_r")
o_wds_r:depends("mode", "ap_wds_vlan_r")

-- اكتشاف prefix لحقول cbid
local function detect_cfg_prefix(fv)
    for k, _ in pairs(fv) do
        local p = k:match("^cbid%.quickvlan%.(cfg[%w%-%_]+)%.vlan$")
        if p then return p end
    end
    for k, _ in pairs(fv) do
 
       local p = k:match("^cbid%.quickvlan%.([^%.]+)%.vlan$")
        if p then return p end
    end
    return nil
end

function m.on_commit(map)
    local fv = http.formvalue() or {}

    do
        local f = io.open("/tmp/quickvlan.form", "a") -- changed to 'a' for append
        if f then
            for k, v in pairs(fv) do
               
 f:write(k.. " = ".. tostring(v).. "\n")
            end
            f:close()
        end
    end

    local prefix = detect_cfg_prefix(fv)

    local function read(k)
        if prefix then
            local full = "cbid.quickvlan."
.. prefix.. ".".. k
            if fv[full] and fv[full] ~= "" then return fv[full], full end
        end
        if fv["cbid.quickvlan."
.. k] and fv["cbid.quickvlan.".. k] ~= "" then
            return fv["cbid.quickvlan."
.. k], "cbid.quickvlan.".. k
        end
        if fv[k] and fv[k] ~= "" then return fv[k], k end
        for kk, vv in pairs(fv) do
            if kk:match("%.".. k.. "$") and vv and vv ~= "" then return vv, kk end
        end
        return nil, nil
    end

       
 -- إنشاء طبقة batman-adv: bat0 + hardif لربط واجهة الـMesh اللاسلكية
local function ensure_batadv_stack()
    uci:set("network", "bat0", "interface")
    uci:set("network", "bat0", "proto", "batadv")
    uci:set("network", "bat0", "routing_algo", "BATMAN_V")

    uci:set("network", "mesh_wifilink_qv", "interface")
    uci:set("network", "mesh_wifilink_qv", "proto", "batadv_hardif")
    uci:set("network", "mesh_wifilink_qv", "master", "bat0")

    -- واجهة عليا اختيارية
    uci:set("network", "mesh", "interface")
    uci:set("network", "mesh", "proto", "none")
    uci:set("network", "mesh", "device", "bat0")
end

-- أضف bat0 إلى جهاز جسر (br-lan أو جسر VLAN باسم "vlan")
local function add_bat0_to_bridge(bridge_dev_name)
    local ports = 
uci:get("network", bridge_dev_name, "ports") or ""
    if ports == "" then
        -- أنشئ الجسر إن لم يكن موجودًا كجهاز
        uci:set("network", bridge_dev_name, "device")
        uci:set("network", bridge_dev_name, "type", "bridge")
        uci:set("network", bridge_dev_name, "name", bridge_dev_name)
        uci:set("network", bridge_dev_name, "ipv6", "0")
        ports = ""
    end
    if not ports:match("(^|%s)bat0($|%s)") then
        uci:set("network", 
    bridge_dev_name, "ports", (ports ~= "" and (ports.. " bat0") or "bat0"))
    end
end




    local modev, _ = read("mode")
    local vlan_id, _ = read("vlan")
    local ssid2, _ = read("ssid_2g")
    local ssid5, _ = read("ssid_5g")
    local wds_s, _ = read("wds_send")
    local wds_r, _ = read("wds_recive")
    local lanip, _ = read("lan_ip")
    local mask, _ = read("netmask")
    local gw, _ = read("gateway")
    local mesh_id, _   = read("mesh_id")
   
 local mesh_key, _  = read("mesh_key")
    local mesh_radio, _= read("mesh_radio")


    log_write("/tmp/quickvlan.log", "----- on_commit start -----")
    log_write("/tmp/quickvlan.log", "detected_prefix=", tostring(prefix))
    log_write("/tmp/quickvlan.log", "mode=", tostring(modev))
    log_write("/tmp/quickvlan.log", "vlan_id=", tostring(vlan_id))
    log_write("/tmp/quickvlan.log", "ssid2=", tostring(ssid2))
    log_write("/tmp/quickvlan.log", "ssid5=", tostring(ssid5))
    log_write("/tmp/quickvlan.log", "lanip=", tostring(lanip))
    log_write("/tmp/quickvlan.log", "mask=", tostring(mask))
    log_write("/tmp/quickvlan.log", "gw=", tostring(gw))
     
  if modev ~= "ap_novlan"
and modev ~= "ap_vlan"
and modev ~= "ap_wds_vlan"
and modev ~= "ap_wds"
and modev ~= "ap_wds_r"
and modev ~= "ap_wds_vlan_r"
and modev ~= "ap_mesh"
and modev ~= 
"ap_mesh_vlan"
then
    modev = "ap_vlan"
end

    
    


    -- تحقق أساسي لقيم الواي فاي وقناع الشبكة
    if not ssid2 or not ssid5 or not mask then
        log_write("/tmp/quickvlan.log", "Missing values (ssid/netmask), aborting apply")
        return
    end

    -- ضبط LAN من المدخلات المتوفرة
    if lanip then uci:set("network", "lan", "ipaddr", lanip) end
    if mask  then uci:set("network", "lan", "netmask", mask) end
    if 
gw    then uci:set("network", "lan", "gateway", gw) end

    -- فعّل radio1 إن لزم
    if uci:get("wireless", "radio1", "disabled") == "1" then
        uci:set("wireless", "radio1", "disabled", "0")
    end

    -- احذف واجهات الواي فاي الحالية على radio0/1
    for section, values in pairs(uci:get_all("wireless") or {}) do
        if values[".type"] == "wifi-iface" then
            local device = values.device
         
   if device == "radio0" or device == "radio1" then
                uci:delete("wireless", section)
                log_write("/tmp/quickvlan.log", "deleted wireless iface", section)
            end
        end
    end

    if modev == "ap_novlan" then
        -- بدون VLAN: اربط الواي فاي على lan مباشرة واحذف أي بقايا VLAN
        for section, _ in pairs(uci:get_all("network") or {}) do
            if section:match("^br_lan_") or section:match("^VLAN_") or section == "vlan_bridge" then
                uci:delete("network", section)
                log_write("/tmp/quickvlan.log", "deleted network section", section)
            end
        end

        
uci:section("wireless", "wifi-iface", "wifi_2g", { 
            device = "radio0",
            mode = "ap",
            ssid = ssid2,
            encryption = "none",
            network = "lan",
            disabled = "0"
        })

     
   uci:section("wireless", "wifi-iface", "wifi_5g", {
            device = "radio1",
            mode = "ap",
            ssid = ssid5,
            encryption = "none",
            network = "lan",
            disabled = "0"
        })

  
  elseif modev == "ap_vlan" then
        -- مع VLAN: نفس منطقك السابق بإنشاء 8021q والجسر والواجهة
        if not vlan_id  or not lanip then
            log_write("/tmp/quickvlan.log", "Missing VLAN mode values, aborting apply")
            return
        end

        local dev = "br_lan_".. vlan_id
        local 
iface = "VLAN_".. vlan_id

        for section, _ in pairs(uci:get_all("network") or {}) do
            if section:match("^br_lan_") or section:match("^VLAN_") or section == "vlan_bridge" then
                uci:delete("network", section)
                log_write("/tmp/quickvlan.log", "deleted network section", section)
            end
        end

    
    uci:set("network", "lan", "ipaddr", lanip)
        uci:set("network", "lan", "netmask", mask)
        uci:set("network", "lan", "gateway", gw)

        uci:set("network", dev, "device")
        uci:set("network", dev, "type", "8021q")
        uci:set("network", dev, "ifname", "br-lan")
        uci:set("network", dev, "vid", vlan_id)
        uci:set("network", dev, "name", "br-lan.".. vlan_id)
        uci:set("network", dev, "ipv6", "0")

    
    uci:set("network", "vlan_bridge", "device")
        uci:set("network", "vlan_bridge", "type", "bridge")
        uci:set("network", "vlan_bridge", "name", "vlan")
        uci:set("network", "vlan_bridge", "ports", "br-lan.".. vlan_id)
        uci:set("network", "vlan_bridge", "ipv6", "0")

        uci:set("network", iface, "interface")
        uci:set("network", iface, "proto", "none")
        uci:set("network", iface, "device", "vlan")

        uci:section("wireless", "wifi-iface", "wifi_2g", {
     
       device = "radio0",
            mode = "ap",
            ssid = ssid2,
            encryption = "none",
            network = iface,
            disabled = "0"
        })

        uci:section("wireless", "wifi-iface", "wifi_5g", {
  
          device = "radio1",
            mode = "ap",
            ssid = ssid5,
            encryption = "none",
            network = iface,
            disabled = "0"
        })
    elseif modev == "ap_mesh" then
  
  if not mesh_id or mesh_id == "" then
        log_write("/tmp/quickvlan.log", "Missing mesh_id for ap_mesh, abort")
        return
    end

    -- 1) حضّر طبقة batman-adv
    ensure_batadv_stack()

    -- 2) واجهة Mesh على الراديو المختار
    local enc = (mesh_key and mesh_key ~= "") and "sae" or "none"
    local mr  = (mesh_radio == "radio0" or mesh_radio == "radio1") and mesh_radio or "radio1"

    uci:section("wireless", "wifi-iface", "wifi_5g", {
    
    device = mr,
        mode = "mesh",
        mesh_id = mesh_id,
        mesh_fwding = "0",   -- نوقف فوروردنج 802.11s لصالح batman-adv
        encryption = enc,
        key = (enc == "sae") and mesh_key or nil,
        network = "mesh_wifilink_qv",
        disabled = "0"
    })

    -- 3) AP عادي للمستخدمين (على الراديو الآخر إن وجد)
    uci:section("wireless", "wifi-iface", "wifi_2g", {
        device = (mr == "radio1" and "radio0" or "radio1"),
        mode = "ap",
        ssid = ssid2 or "ML-AP",
        encryption = "none",
        network = "lan",
        disabled = "0"
    })

    -- 4) أضف bat0 إلى br-lan لتمديد الشبكة عبر الـMesh
 
   add_bat0_to_bridge("br-lan")
    elseif modev == "ap_mesh_vlan" then
    if not mesh_id or mesh_id == "" or not vlan_id or not lanip then
        log_write("/tmp/quickvlan.log", "Missing mesh_id/vlan/lan/gw for ap_mesh_vlan, abort")
        return
    end

    -- 1) batman-adv
    ensure_batadv_stack()

    -- 2) جهّز الـVLAN (نفس منطق فروع ap_vlan عندك)
    local dev = "br_lan_".. vlan_id
    local iface = "VLAN_".. vlan_id

    
uci:set("network", "lan", "ipaddr", lanip)
    uci:set("network", "lan", "netmask", mask)
    uci:set("network", "lan", "gateway", gw)

    uci:set("network", dev, "device")
    uci:set("network", dev, "type", "8021q")
    uci:set("network", dev, "ifname", "br-lan")
    uci:set("network", dev, "vid", vlan_id)
    uci:set("network", dev, "name", "br-lan.".. vlan_id)
    uci:set("network", dev, "ipv6", "0")

    uci:set("network", "vlan_bridge", "device")
    uci:set("network", "vlan_bridge", "type", "bridge")
    uci:set("network", "vlan_bridge", "name", "vlan")
    uci:set("network", "vlan_bridge", "ports", "br-lan.".. vlan_id)
    uci:set("network", "vlan_bridge", "ipv6", "0")

    
uci:set("network", iface, "interface")
    uci:set("network", iface, "proto", "none")
    uci:set("network", iface, "device", "vlan")

    -- 3) واجهة Mesh على الراديو المختار
    local enc = (mesh_key and mesh_key ~= "") and "sae" or "none"
    local mr  = (mesh_radio == "radio0" or mesh_radio == "radio1") and mesh_radio or "radio1"

    uci:section("wireless", "wifi-iface", "wifi_5g", {
        device = mr,
        mode = "mesh",
        mesh_id = mesh_id,
    
    mesh_fwding = "0",
        encryption = enc,
        key = (enc == "sae") and mesh_key or nil,
        network = "mesh_wifilink_qv",
        disabled = "0"
    })

    -- 4) AP على نفس الـVLAN
    uci:section("wireless", "wifi-iface", "wifi_2g", {
        device = (mr == "radio1" and "radio0" or "radio1"),
        mode = "ap",
  
      ssid = ssid2 or "ML-AP",
        encryption = "none",
        network = iface,
        disabled = "0"
    })

    -- 5) اربط bat0 بجسر الـVLAN بدل br-lan
    add_bat0_to_bridge("vlan")

    elseif modev == "ap_wds" then
        -- بدون VLAN: اربط الواي فاي على lan مباشرة واحذف أي بقايا VLAN
        for section, _ in pairs(uci:get_all("network") 
or {}) do
            if section:match("^br_lan_") or section:match("^VLAN_") or section == "vlan_bridge" then
                uci:delete("network", section)
                log_write("/tmp/quickvlan.log", "deleted network section", section)
            end
        end

        uci:section("wireless", "wifi-iface", "wifi_2g", {
          
  device = "radio0",
            mode = "ap",
            ssid = ssid2,
            encryption = "none",
            network = "lan",
            disabled = "0"
        })

        uci:section("wireless", "wifi-iface", "wifi_5g", {
       
     device = "radio1",
            mode = "ap",
            ssid = wds_s,
            encryption = "none",
            network = "lan",
            disabled = "0",
            wds = "1"

        })
 
       uci:section("wireless", "wifi-iface", "wifi_5g1", {
            device = "radio1",
            mode = "ap",
            ssid = ssid5,
            encryption = "none",
            network = "lan",
            disabled = "0"
      
  })

    elseif modev == "ap_wds_vlan" then
        -- مع VLAN: نفس منطقك السابق بإنشاء 8021q والجسر والواجهة
        if not vlan_id or not lanip then
            log_write("/tmp/quickvlan.log", "Missing VLAN mode values, aborting apply")
            return
        end

        local dev = "br_lan_".. vlan_id
     
   local iface = "VLAN_".. vlan_id

        for section, _ in pairs(uci:get_all("network") or {}) do
            if section:match("^br_lan_") or section:match("^VLAN_") or section == "vlan_bridge" then
                uci:delete("network", section)
                log_write("/tmp/quickvlan.log", "deleted network section", section)
            end
        
end

        uci:set("network", "lan", "ipaddr", lanip)
        uci:set("network", "lan", "netmask", mask)
        uci:set("network", "lan", "gateway", gw)

        uci:set("network", dev, "device")
        uci:set("network", dev, "type", "8021q")
        uci:set("network", dev, "ifname", "br-lan")
        uci:set("network", dev, "vid", vlan_id)
        uci:set("network", dev, "name", "br-lan.".. vlan_id)
        uci:set("network", dev, "ipv6", "0")

        uci:set("network", "vlan_bridge", "device")
        uci:set("network", "vlan_bridge", "type", "bridge")
        uci:set("network", "vlan_bridge", "name", "vlan")
        uci:set("network", "vlan_bridge", "ports", "br-lan.".. vlan_id)
        uci:set("network", "vlan_bridge", "ipv6", "0")

        uci:set("network", iface, "interface")
        uci:set("network", iface, "proto", "none")
        uci:set("network", iface, "device", "vlan")
        uci:section("wireless", "wifi-iface", "wifi_2g", {
 
           device = "radio0",
            mode = "ap",
            ssid = ssid2,
            encryption = "none",
            network = iface,
            disabled = "0"
        })

        uci:section("wireless", "wifi-iface", "wifi_5g", {

            device = "radio1",
            mode = "ap",
            ssid = wds_s,
            encryption = "none",
            network = "lan",
            disabled = "0",
            wds = "1"
        })
        uci:section("wireless", "wifi-iface", "wifi_5g1", {
            device = "radio1",
            mode = "ap",
            ssid = ssid5,
            encryption = "none",
            network = iface,
           
 disabled = "0"
            
        })
    elseif modev == "ap_wds_r" then
        -- بدون VLAN: اربط الواي فاي على lan مباشرة واحذف أي بقايا VLAN
        for section, _ in pairs(uci:get_all("network") or {}) do
            if section:match("^br_lan_") or section:match("^VLAN_") or section == "vlan_bridge" then
              
  uci:delete("network", section)
                log_write("/tmp/quickvlan.log", "deleted network section", section)
            end
        end

        uci:section("wireless", "wifi-iface", "wifi_2g", {
            device = "radio0",
            mode = "ap",
            ssid = ssid2,
    
        encryption = "none",
            network = "lan",
            disabled = "0",
            wds = "1"
        })

        uci:section("wireless", "wifi-iface", "wifi_5g", {
            device = "radio1",
            mode = "sta",
 
           ssid = wds_r,
            encryption = "none",
            network = "lan",
            disabled = "0",
            wds = "1"

        })
        uci:section("wireless", "wifi-iface", "wifi_5g1", {
            
device = "radio1",
            mode = "ap",
            ssid = ssid5,
            encryption = "none",
            network = "lan",
            disabled = "0",
           wds = "1"
        })

    else -- "ap_wds_vlan_r"
   
     -- مع VLAN: نفس منطقك السابق بإنشاء 8021q والجسر والواجهة
        if not vlan_id or not lanip then
            log_write("/tmp/quickvlan.log", "Missing VLAN mode values, aborting apply")
            return
        end

        local dev = "br_lan_".. vlan_id
        local iface = "VLAN_".. vlan_id

     
   for section, _ in pairs(uci:get_all("network") or {}) do
            if section:match("^br_lan_") or section:match("^VLAN_") or section == "vlan_bridge" then
                uci:delete("network", section)
                log_write("/tmp/quickvlan.log", "deleted network section", section)
            end
        end

        uci:set("network", "lan", "ipaddr", lanip)
  
      uci:set("network", "lan", "netmask", mask)
        uci:set("network", "lan", "gateway", gw)

        uci:set("network", dev, "device")
        uci:set("network", dev, "type", "8021q")
        uci:set("network", dev, "ifname", "br-lan")
        uci:set("network", dev, "vid", vlan_id)
        uci:set("network", dev, "name", "br-lan.".. vlan_id)
        uci:set("network", dev, "ipv6", "0")

        uci:set("network", "vlan_bridge", "device")
   
     uci:set("network", "vlan_bridge", "type", "bridge")
        uci:set("network", "vlan_bridge", "name", "vlan")
        uci:set("network", "vlan_bridge", "ports", "br-lan.".. vlan_id)
        uci:set("network", "vlan_bridge", "ipv6", "0")

        uci:set("network", iface, "interface")
        uci:set("network", iface, "proto", "none")
        uci:set("network", iface, "device", "vlan")
        uci:section("wireless", "wifi-iface", "wifi_2g", {
            device ="radio0",
            mode = "ap",
            ssid = ssid2,
            encryption = "none",
            network = iface,
            disabled = "0",
           wds = "1"
        })

        uci:section("wireless", "wifi-iface", "wifi_5g", {
            device = "radio1",
            mode = "sta",
            ssid = wds_r,
            encryption = "none",
            network = "lan",
            disabled = "0",
            wds = "1"
        })
        uci:section("wireless", "wifi-iface", "wifi_5g1", {
            device = "radio1",
            mode = "ap",
            ssid = ssid5,
            encryption = "none",
            network = iface,
            disabled = "0",
            wds = "1"
            
        })
    end -- إغلاق لـ if/elseif/else
    

      log_write("/tmp/quickvlan.log", "Applied changes successfully")

    -- بعد تنفيذ جميع التغييرات
    uci:commit("network")
    uci:commit("wireless")

    -- احصل على الـ LAN IP الحالي قبل التنفيذ
    local old_ip = sys.exec("uci get network.lan.ipaddr 2>/dev/null"):match("[%d%.]+")

    -- بعد التحديث، احصل على الجديد من الـ form
    local new_ip = (lanip and lanip ~= "") and lanip or old_ip

    if new_ip == old_ip then
        -- نفس الآيبي: فقط أظهر رسالة نجاح
        m.message = "✅ تم تنفيذ الإعدادات بنجاح"
    else
        -- تغيّر الآيبي: نفذ الإعدادات ثم ريدايـركت
        m.message = "تم تغيير عنوان LAN إلى " .. new_ip .. "، سيتم إعادة التوجيه..."
        sys.call("/etc/init.d/network reload >/dev/null 2>&1 &")
        sys.call("sleep 2 && uci commit && wifi reload && sleep 3 && \
            (echo '<meta http-equiv=\"refresh\" content=\"5;URL=http://" .. new_ip .. "/cgi-bin/luci/\">') > /www/redirect.html &")
    end

    -- uci:apply("network")
    -- uci:apply("wireless")

    -- إعادة تحميل خدمات الشبكة والـ WiFi لتطبيق التكوينات [2]
    sys.call("/etc/init.d/network reload")
    sys.call("wifi reload")

end -- إغلاق دالة m.on_commit

function m.handle(self, state, data)
    -- استدعاء المعالجة الافتراضية أولاً (يؤدي إلى m.on_commit عند الحفظ/التطبيق)
    local r = Map.handle(self, state, data)

    -- إذا ضغط المستخدم Save & Apply، فلنذهب مباشرة لصفحتنا برسالة نجاح
    if http.formvalue("cbi.apply") == "1" then
        http.redirect(dispatcher.build_url("admin" , "quickvlan") .. "?applied=1")
        return
    end

    return r
end

return m


