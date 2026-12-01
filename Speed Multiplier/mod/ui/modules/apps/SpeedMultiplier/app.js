angular.module('beamng.apps')
.directive('speedMultiplier', [function () {
  'use strict'

  var STYLE =
    '.spm-root{box-sizing:border-box;width:100%;height:100%;padding:10px 12px;display:flex;flex-direction:column;' +
      'justify-content:space-between;font-family:inherit;color:#f2f4f7;background:rgba(18,20,26,0.82);' +
      'border-radius:6px;user-select:none;}' +
    '.spm-head{display:flex;align-items:baseline;justify-content:space-between;}' +
    '.spm-title{font-size:12px;letter-spacing:0.12em;text-transform:uppercase;color:#aab2bf;}' +
    '.spm-value{font-size:26px;font-weight:700;line-height:1;font-variant-numeric:tabular-nums;color:#ff8a1f;}' +
    '.spm-value.spm-stock{color:#d6dae1;}' +
    '.spm-slider{-webkit-appearance:none;appearance:none;width:100%;height:22px;margin:6px 0 2px;background:transparent;cursor:pointer;}' +
    '.spm-slider:focus{outline:none;}' +
    '.spm-slider::-webkit-slider-runnable-track{height:6px;border-radius:3px;' +
      'background:linear-gradient(to right,#ff8a1f 0%,#ff8a1f var(--spm-fill),#3a404c var(--spm-fill),#3a404c 100%);}' +
    '.spm-slider::-webkit-slider-thumb{-webkit-appearance:none;width:18px;height:18px;margin-top:-6px;border-radius:50%;' +
      'background:#fff;border:3px solid #ff8a1f;box-shadow:0 1px 4px rgba(0,0,0,0.5);}' +
    '.spm-scale{display:flex;justify-content:space-between;font-size:10px;color:#7d8696;margin-bottom:6px;}' +
    '.spm-presets{display:flex;gap:4px;}' +
    '.spm-btn{flex:1;padding:4px 0;font-size:12px;font-weight:600;color:#d6dae1;background:#2a2f39;border:1px solid #3a404c;' +
      'border-radius:4px;cursor:pointer;}' +
    '.spm-btn:hover{background:#353b47;}' +
    '.spm-btn.spm-on{color:#141414;background:#ff8a1f;border-color:#ff8a1f;}' +
    '.spm-status{display:flex;align-items:center;gap:6px;margin-top:7px;font-size:11px;color:#aab2bf;min-height:14px;}' +
    '.spm-dot{width:7px;height:7px;border-radius:50%;background:#5b6372;flex:none;}' +
    '.spm-dot.spm-boost{background:#ff8a1f;box-shadow:0 0 6px #ff8a1f;}' +
    '.spm-dot.spm-ready{background:#3fb37f;}'

  var PRESETS = [1, 2, 3, 5, 10]

  var STATUS_TEXT = {
    off: 'Off: stock speed',
    noThrottle: 'Ready: press the throttle',
    neutral: 'In neutral or park',
    braking: 'Braking',
    airborne: 'Driven wheels off the ground',
    engineOff: 'Engine is off',
    noEngine: 'This vehicle has no engine',
    speedLimit: 'At the 1000 km/h safety limit'
  }

  return {
    template:
      '<div class="bngApp spm-root">' +
        '<style>' + STYLE + '</style>' +
        '<div>' +
          '<div class="spm-head">' +
            '<span class="spm-title">Speed Multiplier</span>' +
            '<span class="spm-value" ng-class="{\'spm-stock\': value <= 1}">{{ value | number:1 }}&times;</span>' +
          '</div>' +
          '<input class="spm-slider" type="range" min="{{ min }}" max="{{ max }}" step="0.1" ' +
            'style="--spm-fill: {{ fillPercent() }}%">' +
          '<div class="spm-scale"><span>{{ min }}&times; stock</span><span>{{ max }}&times;</span></div>' +
          '<div class="spm-presets">' +
            '<button class="spm-btn" ng-repeat="p in presets" ng-class="{\'spm-on\': isPreset(p)}" ' +
              'ng-click="choose(p)">{{ p === 1 ? \'Off\' : p + \'\u00d7\' }}</button>' +
          '</div>' +
        '</div>' +
        '<div class="spm-status">' +
          '<span class="spm-dot" ng-class="{\'spm-boost\': status === \'boosting\', \'spm-ready\': status === \'noThrottle\'}"></span>' +
          '<span>{{ statusText() }}</span>' +
        '</div>' +
      '</div>',
    replace: true,
    restrict: 'EA',
    scope: true,
    link: function (scope, element) {
      scope.min = 1
      scope.max = 10
      scope.value = 1
      scope.presets = PRESETS
      scope.status = 'off'
      scope.accelG = 0
      scope.hasVehicle = true

      var slider = element[0].querySelector('.spm-slider')
      var dragging = false
      var sendTimer = null
      var pendingValue = null
      var lastSent = 0
      var lastUserInput = 0
      var SEND_INTERVAL = 60 // ms
      var ECHO_IGNORE = 400 // ms: ignore the game's echoes of older values right after the slider moves

      function lua (code) {
        if (window.bngApi && bngApi.engineLua) bngApi.engineLua(code)
      }

      function sendNow (value) {
        lastSent = Date.now()
        lua('local e = rawget(_G, "speedMultiplier") if e then e.setMultiplier(' + Number(value).toFixed(2) + ') end')
      }

      // send while dragging, at most every SEND_INTERVAL ms, and always send the final value
      function send (value) {
        pendingValue = value
        var wait = SEND_INTERVAL - (Date.now() - lastSent)
        if (wait <= 0) {
          sendNow(pendingValue)
          pendingValue = null
        } else if (!sendTimer) {
          sendTimer = setTimeout(function () {
            sendTimer = null
            if (pendingValue !== null) {
              sendNow(pendingValue)
              pendingValue = null
            }
          }, wait)
        }
      }

      function setValue (value, fromUser) {
        value = Math.min(scope.max, Math.max(scope.min, Math.round(Number(value) * 10) / 10))
        if (isNaN(value)) return
        scope.value = value
        if (!dragging || !fromUser) slider.value = String(value)
        if (fromUser) {
          lastUserInput = Date.now()
          send(value)
        }
      }

      scope.fillPercent = function () {
        return ((scope.value - scope.min) / (scope.max - scope.min)) * 100
      }

      scope.isPreset = function (p) {
        return Math.abs(scope.value - p) < 0.05
      }

      scope.choose = function (p) {
        setValue(p, true)
      }

      scope.statusText = function () {
        if (scope.value <= 1) return STATUS_TEXT.off
        if (!scope.hasVehicle) return 'No vehicle to boost'
        if (scope.status === 'boosting') return 'Boosting: +' + scope.accelG.toFixed(2) + ' g'
        return STATUS_TEXT[scope.status] || 'Waiting for vehicle...'
      }

      slider.addEventListener('input', function () {
        dragging = true
        var v = parseFloat(slider.value)
        scope.$evalAsync(function () { setValue(v, true) })
      })
      slider.addEventListener('change', function () {
        dragging = false
        var v = parseFloat(slider.value)
        scope.$evalAsync(function () { setValue(v, true) })
        // give the keyboard back to the game so the arrow keys keep driving
        slider.blur()
      })

      scope.$on('SpeedMultiplierState', function (event, data) {
        if (!data) return
        scope.$evalAsync(function () {
          if (typeof data.min === 'number') scope.min = data.min
          if (typeof data.max === 'number') scope.max = data.max
          scope.hasVehicle = data.hasVehicle !== false
          if (!dragging && pendingValue === null && Date.now() - lastUserInput > ECHO_IGNORE) setValue(data.multiplier, false)
          if (scope.value <= 1) scope.status = 'off'
        })
      })

      scope.$on('SpeedMultiplierStatus', function (event, data) {
        if (!data) return
        scope.$evalAsync(function () {
          scope.status = data.state || 'off'
          scope.accelG = Number(data.accelG) || 0
        })
      })

      scope.$on('VehicleFocusChanged', function () {
        scope.$evalAsync(function () { scope.status = scope.value > 1 ? 'waiting' : 'off' })
      })

      slider.value = String(scope.value)
      // load the game-engine side if needed (normally the modScript already did) and ask for the saved value
      lua('if not rawget(_G, "speedMultiplier") then setExtensionUnloadMode("speedMultiplier", "manual") extensions.load("speedMultiplier") end ' +
          'local e = rawget(_G, "speedMultiplier") if e then e.requestState() end')

      scope.$on('$destroy', function () {
        if (sendTimer) clearTimeout(sendTimer)
        if (pendingValue !== null) sendNow(pendingValue)
      })
    }
  }
}])
