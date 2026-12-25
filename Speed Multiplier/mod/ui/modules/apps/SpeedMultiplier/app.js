angular.module('beamng.apps')
.directive('speedMultiplier', [function () {
  'use strict'

  var STYLE =
    '.spm-root{box-sizing:border-box;width:100%;height:100%;padding:10px 12px;display:flex;flex-direction:column;gap:7px;overflow-x:hidden;' +
      'overflow-y:auto;font-family:inherit;color:#f2f4f7;background:linear-gradient(160deg,rgba(26,29,37,0.92),rgba(14,16,21,0.88));' +
      'border-radius:10px;border:1px solid rgba(255,255,255,0.08);user-select:none;}' +
    '.spm-root::-webkit-scrollbar{width:5px;}.spm-root::-webkit-scrollbar-thumb{background:#4a5160;border-radius:3px;}' +
    '.spm-root>*{flex:none;}' +
    '.spm-head{display:flex;align-items:center;gap:8px;}' +
    '.spm-title{flex:1;font-size:11px;font-weight:600;letter-spacing:0.1em;text-transform:uppercase;color:#b4bbc7;}' +
    '.spm-value{font-size:26px;font-weight:700;line-height:1;font-variant-numeric:tabular-nums;color:#ff8a1f;}' +
    '.spm-value.spm-quiet{color:#e3e6eb;}' +
    '.spm-gear{width:26px;height:26px;padding:4px;border:0;border-radius:6px;background:transparent;color:#aab2bf;cursor:pointer;}' +
    '.spm-gear:hover{background:#2f3541;color:#fff;}.spm-gear.spm-on{background:#2f3541;color:#ff8a1f;}.spm-gear svg{display:block;width:18px;height:18px;}' +
    '.spm-slider{-webkit-appearance:none;appearance:none;width:100%;height:20px;margin:0;background:transparent;cursor:pointer;}' +
    '.spm-slider:focus{outline:none;}.spm-slider:disabled{opacity:0.45;cursor:default;}' +
    '.spm-slider::-webkit-slider-runnable-track{height:6px;border-radius:3px;' +
      'background:linear-gradient(to right,#ff8a1f 0%,#ff8a1f var(--fill),#3a404c var(--fill),#3a404c 100%);}' +
    '.spm-slider::-webkit-slider-thumb{-webkit-appearance:none;width:18px;height:18px;margin-top:-6px;border-radius:50%;' +
      'background:#fff;border:3px solid #ff8a1f;box-shadow:0 1px 4px rgba(0,0,0,0.5);}' +
    '.spm-row{display:flex;align-items:center;gap:5px;}' +
    '.spm-btn{flex:1;min-width:0;padding:5px 4px;font:inherit;font-size:12px;font-weight:600;color:#dfe3e9;background:#2a2f39;' +
      'border:1px solid #3d4451;border-radius:6px;cursor:pointer;}' +
    '.spm-btn:hover{background:#363d4a;}.spm-btn.spm-on{color:#1a1206;background:#ff8a1f;border-color:#ff8a1f;}' +
    '.spm-btn:disabled{opacity:0.45;cursor:default;}' +
    '.spm-options{display:flex;flex-direction:column;gap:7px;padding-top:7px;border-top:1px solid rgba(255,255,255,0.1);font-size:12px;}' +
    '.spm-label{flex:1;color:#ccd2db;}' +
    '.spm-switch{flex:none;position:relative;width:34px;height:18px;padding:0;border:0;border-radius:9px;background:#454c5a;cursor:pointer;}' +
    '.spm-switch::after{content:"";position:absolute;top:2px;left:2px;width:14px;height:14px;border-radius:50%;background:#fff;transition:left 0.12s;}' +
    '.spm-switch.spm-on{background:#ff8a1f;}.spm-switch.spm-on::after{left:18px;}' +
    '.spm-status{display:flex;align-items:center;gap:6px;margin-top:auto;font-size:11px;color:#b4bbc7;min-height:14px;}' +
    '.spm-dot{width:7px;height:7px;border-radius:50%;background:#5b6372;flex:none;}' +
    '.spm-dot.spm-live{background:#ff8a1f;box-shadow:0 0 6px #ff8a1f;}' +
    '.spm-live{display:flex;align-items:baseline;gap:5px;font-variant-numeric:tabular-nums;}' +
    '.spm-speed{font-size:20px;font-weight:700;line-height:1;}.spm-unit{font-size:11px;color:#b4bbc7;}' +
    '.spm-top{margin-left:auto;font-size:11px;color:#b4bbc7;}' +
    '.spm-bar{height:4px;border-radius:2px;background:#3a404c;overflow:hidden;}' +
    '.spm-bar div{height:100%;background:#ff8a1f;transition:width 0.25s linear;}'

  var GEAR =
    '<button class="spm-gear" ng-class="{\'spm-on\': showOptions}" ng-click="showOptions = !showOptions" title="Options">' +
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round">' +
        '<path d="M4 7h9M19 7h1M4 17h1M11 17h9"></path><circle cx="16" cy="7" r="2.5"></circle><circle cx="8" cy="17" r="2.5"></circle></svg></button>'

  function option (label, model, action) {
    return '<div class="spm-row"><span class="spm-label">' + label + '</span>' +
      '<button class="spm-switch" ng-class="{\'spm-on\': ' + model + '}" ng-click="' + action + '"></button></div>'
  }

  var PRESETS = [1, 2, 3, 5, 10]
  var KMH = 3.6
  var MPH = 2.23694

  var STATUS_TEXT = {
    off: 'Stock speed',
    noThrottle: 'Ready: press the throttle',
    waitButton: 'Ready: hold the boost button (G)',
    neutral: 'In neutral or park',
    braking: 'Braking',
    airborne: 'Driven wheels off the ground',
    engineOff: 'Engine is off',
    noEngine: 'This vehicle has no engine',
    ownLimit: 'At your speed limit',
    speedLimit: 'At the 1000 km/h safety limit'
  }

  return {
    template:
      '<div class="bngApp spm-root">' +
        '<style>' + STYLE + '</style>' +
        '<div class="spm-head"><span class="spm-title">Speed Multiplier</span>' +
          '<span class="spm-value" ng-class="{\'spm-quiet\': value <= 1}">{{ value | number:1 }}&times;</span>' + GEAR + '</div>' +
        '<input class="spm-slider spm-main" type="range" min="{{ min }}" max="{{ max }}" step="0.1" style="--fill: {{ percent(value, min, max) }}%">' +
        '<div class="spm-row">' +
          '<button class="spm-btn" ng-repeat="p in presets" ng-class="{\'spm-on\': isPreset(p)}" ' +
            'ng-click="choose(p)">{{ p === 1 ? \'Off\' : p + \'\u00d7\' }}</button>' +
        '</div>' +
        '<div ng-if="value > 1">' +
          '<div class="spm-live"><span class="spm-speed">{{ speedText(speed) }}</span><span class="spm-unit">{{ unit() }}</span>' +
            '<span class="spm-top">Fastest {{ speedText(fastest) }}</span></div>' +
          '<div class="spm-bar" style="margin-top:5px"><div style="width:{{ boostPercent() }}%"></div></div>' +
        '</div>' +
        '<div class="spm-options" ng-show="showOptions">' +
          '<div class="spm-row"><span class="spm-label">Boost</span>' +
            '<button class="spm-btn" ng-class="{\'spm-on\': mode !== \'hold\'}" ng-click="set(\'mode\', \'always\')">Always</button>' +
            '<button class="spm-btn" ng-class="{\'spm-on\': mode === \'hold\'}" ng-click="set(\'mode\', \'hold\')">Hold G</button></div>' +
          option('Stronger brakes', 'brakes', 'set(\'brakes\', !brakes)') +
          option('High-speed grip', 'grip', 'set(\'grip\', !grip)') +
          '<div class="spm-row"><span class="spm-label">Speed limit</span><span>{{ topSpeed > 0 ? speedText(topSpeed / 3.6) + \' \' + unit() : \'None\' }}</span></div>' +
          '<input class="spm-slider spm-limit" type="range" min="0" max="{{ maxTopSpeed }}" step="10" style="--fill: {{ percent(topSpeed, 0, maxTopSpeed) }}%">' +
          '<div class="spm-row"><span class="spm-label">Units</span>' +
            '<button class="spm-btn" ng-class="{\'spm-on\': !mph}" ng-click="units(\'kmh\')">km/h</button>' +
            '<button class="spm-btn" ng-class="{\'spm-on\': mph}" ng-click="units(\'mph\')">mph</button></div>' +
        '</div>' +
        '<div class="spm-status"><span class="spm-dot" ng-class="{\'spm-live\': status === \'boosting\'}"></span><span>{{ statusText() }}</span></div>' +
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
      scope.speed = 0
      scope.fastest = 0
      scope.hasVehicle = true
      scope.showOptions = false
      scope.mode = 'always'
      scope.brakes = true
      scope.grip = true
      scope.topSpeed = 0
      scope.maxTopSpeed = 1000
      scope.mph = false

      var slider = element[0].querySelector('.spm-main')
      var limit = element[0].querySelector('.spm-limit')
      var dragging = false
      var sendTimer = null
      var pending = {}
      var lastSent = 0
      var lastUserInput = 0
      var SEND_INTERVAL = 60 // ms
      var ECHO_IGNORE = 400 // ms: ignore the game's echoes of older values right after a slider moves

      function lua (code) {
        if (window.bngApi && bngApi.engineLua) bngApi.engineLua(code)
      }
      function call (code) {
        lua('local e = rawget(_G, "speedMultiplier") if e then e.' + code + ' end')
      }

      function flush () {
        lastSent = Date.now()
        var values = pending
        pending = {}
        Object.keys(values).forEach(function (key) { call('setOption("' + key + '", ' + values[key] + ', 0)') })
      }

      // send while dragging, at most every SEND_INTERVAL ms, and always send the final value
      function send (key, value) {
        lastUserInput = Date.now()
        pending[key] = typeof value === 'string' ? '"' + value + '"' : String(value)
        var wait = SEND_INTERVAL - (Date.now() - lastSent)
        if (wait <= 0) flush()
        else if (!sendTimer) sendTimer = setTimeout(function () { sendTimer = null; flush() }, wait)
      }

      function setValue (value, fromUser) {
        value = Math.min(scope.max, Math.max(scope.min, Math.round(Number(value) * 10) / 10))
        if (isNaN(value)) return
        scope.value = value
        if (!dragging || !fromUser) slider.value = String(value)
        if (fromUser) send('multiplier', value.toFixed(2) * 1)
      }

      scope.percent = function (value, lo, hi) { return (value - lo) / (hi - lo) * 100 }
      scope.isPreset = function (p) { return Math.abs(scope.value - p) < 0.05 }
      scope.choose = function (p) { setValue(p, true) }
      scope.set = function (key, value) { scope[key] = value; send(key, value) }
      scope.units = function (id) { scope.mph = id === 'mph'; lastUserInput = Date.now(); call('setUnits("' + id + '")') }
      scope.unit = function () { return scope.mph ? 'mph' : 'km/h' }
      scope.speedText = function (metersPerSecond) { return Math.round(metersPerSecond * (scope.mph ? MPH : KMH)) }
      scope.boostPercent = function () { return scope.status === 'boosting' ? Math.min(100, scope.accelG / 1.5 * 100) : 0 }

      scope.statusText = function () {
        if (scope.value <= 1) return STATUS_TEXT.off
        if (!scope.hasVehicle) return 'No vehicle to boost'
        if (scope.status === 'boosting') return 'Boosting: +' + scope.accelG.toFixed(2) + ' g'
        return STATUS_TEXT[scope.status] || 'Waiting for vehicle...'
      }

      function bind (input, change) {
        input.addEventListener('input', function () {
          dragging = true
          var v = parseFloat(input.value)
          scope.$evalAsync(function () { change(v) })
        })
        input.addEventListener('change', function () {
          dragging = false
          var v = parseFloat(input.value)
          scope.$evalAsync(function () { change(v) })
          // give the keyboard back to the game so the arrow keys keep driving
          input.blur()
        })
      }
      bind(slider, function (v) { setValue(v, true) })
      bind(limit, function (v) { scope.set('topSpeed', v) })

      scope.$on('SpeedMultiplierState', function (event, data) {
        if (!data) return
        scope.$evalAsync(function () {
          if (typeof data.min === 'number') scope.min = data.min
          if (typeof data.max === 'number') scope.max = data.max
          if (typeof data.maxTopSpeed === 'number') scope.maxTopSpeed = data.maxTopSpeed
          scope.hasVehicle = data.hasVehicle !== false
          if (!dragging && !sendTimer && Date.now() - lastUserInput > ECHO_IGNORE) {
            setValue(data.multiplier, false)
            scope.mode = data.mode
            scope.brakes = !!data.brakes
            scope.grip = !!data.grip
            scope.mph = !!data.mph
            scope.topSpeed = Number(data.topSpeed) || 0
            limit.value = String(scope.topSpeed)
          }
          if (scope.value <= 1) scope.status = 'off'
        })
      })

      scope.$on('SpeedMultiplierStatus', function (event, data) {
        if (!data) return
        scope.$evalAsync(function () {
          scope.status = data.state || 'off'
          scope.accelG = Number(data.accelG) || 0
          scope.speed = Number(data.speed) || 0
          scope.fastest = Number(data.fastest) || 0
        })
      })

      scope.$on('VehicleFocusChanged', function () {
        scope.$evalAsync(function () { scope.status = scope.value > 1 ? 'waiting' : 'off' })
      })

      slider.value = String(scope.value)
      // load the game-engine side if needed (normally the modScript already did) and ask for the saved values
      lua('if not rawget(_G, "speedMultiplier") then setExtensionUnloadMode("speedMultiplier", "manual") extensions.load("speedMultiplier") end ' +
          'local e = rawget(_G, "speedMultiplier") if e then e.requestState() end')

      scope.$on('$destroy', function () {
        if (sendTimer) clearTimeout(sendTimer)
        if (Object.keys(pending).length) flush()
      })
    }
  }
}])
