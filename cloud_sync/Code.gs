const SECRET_TOKEN = "FI_KEY_2026_9xK7pL2mQ8vR4nW";
const SHEET_NAME = "Keys";

function getOrCreateSheet_() {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  let sh = ss.getSheetByName(SHEET_NAME);
  if (!sh) {
    sh = ss.insertSheet(SHEET_NAME);
    sh.appendRow(["UDID", "DeviceName", "Model", "iOS", "UpdatedAt", "KeyJSON"]);
    sh.setFrozenRows(1);
  }
  return sh;
}

function jsonOut_(obj) {
  return ContentService
    .createTextOutput(JSON.stringify(obj))
    .setMimeType(ContentService.MimeType.JSON);
}

function doGet(e) {
  const p = (e && e.parameter) ? e.parameter : {};
  if (p.token !== SECRET_TOKEN) {
    return jsonOut_({ status: "error", message: "Unauthorized" });
  }
  if (p.action === "ping") {
    return jsonOut_({ status: "ok", message: "FakeInfo Cloud Key ready" });
  }
  const udid = (p.udid || "").trim();
  if (!udid) {
    return jsonOut_({ status: "error", message: "Missing udid" });
  }
  const sh = getOrCreateSheet_();
  const rows = sh.getDataRange().getValues();
  for (let i = 1; i < rows.length; i++) {
    if (String(rows[i][0]).trim() === udid) {
      let data = {};
      try { data = JSON.parse(rows[i][5] || "{}"); } catch (err) {}
      return jsonOut_({
        status: "found",
        udid: udid,
        device_name: rows[i][1] || "",
        model: rows[i][2] || "",
        ios: rows[i][3] || "",
        updated_at: rows[i][4] || "",
        data: data
      });
    }
  }
  return jsonOut_({ status: "not_found", udid: udid });
}

function doPost(e) {
  let body = {};
  try {
    body = JSON.parse(e.postData.contents || "{}");
  } catch (err) {
    return jsonOut_({ status: "error", message: "Invalid JSON" });
  }
  if (body.token !== SECRET_TOKEN) {
    return jsonOut_({ status: "error", message: "Unauthorized" });
  }
  const udid = String(body.udid || "").trim();
  const data = body.data || {};
  if (!udid || !data.Packaged || !data.Packaged6) {
    return jsonOut_({ status: "error", message: "Missing udid or Packaged keys" });
  }

  const sh = getOrCreateSheet_();
  const rows = sh.getDataRange().getValues();
  const nowStr = Utilities.formatDate(new Date(), "Asia/Ho_Chi_Minh", "yyyy-MM-dd HH:mm:ss");
  const keyJson = JSON.stringify(data);

  for (let i = 1; i < rows.length; i++) {
    if (String(rows[i][0]).trim() === udid) {
      sh.getRange(i + 1, 2, 1, 5).setValues([[
        body.device_name || rows[i][1] || "",
        body.model || rows[i][2] || "",
        body.ios || rows[i][3] || "",
        nowStr,
        keyJson
      ]]);
      return jsonOut_({ status: "updated", udid: udid, updated_at: nowStr });
    }
  }

  sh.appendRow([
    udid,
    body.device_name || "",
    body.model || "",
    body.ios || "",
    nowStr,
    keyJson
  ]);
  return jsonOut_({ status: "created", udid: udid, updated_at: nowStr });
}
