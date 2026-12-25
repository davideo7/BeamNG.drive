angular.module('beamng.apps')
.directive('vehicleSize', [function () {
  'use strict'

  var STYLE =
    '.vsz-root{box-sizing:border-box;width:100%;height:100%;padding:10px 12px;display:flex;flex-direction:column;gap:7px;overflow-x:hidden;' +
      'overflow-y:auto;font-family:inherit;color:#f2f4f7;background:linear-gradient(160deg,rgba(26,29,37,0.92),rgba(14,16,21,0.88));' +
      'border-radius:10px;border:1px solid rgba(255,255,255,0.08);user-select:none;}' +
    '.vsz-root::-webkit-scrollbar{width:5px;}.vsz-root::-webkit-scrollbar-thumb{background:#4a5160;border-radius:3px;}' +
    '.vsz-root>*{flex:none;}' +
    '.vsz-head{display:flex;align-items:center;gap:8px;}' +
    '.vsz-title{flex:1;font-size:11px;font-weight:600;letter-spacing:0.1em;text-transform:uppercase;color:#b4bbc7;}' +
    '.vsz-value{font-size:26px;font-weight:700;line-height:1;font-variant-numeric:tabular-nums;color:#3fb7e8;}' +
    '.vsz-value.vsz-quiet{color:#e3e6eb;}' +
    '.vsz-gear{width:26px;height:26px;padding:4px;border:0;border-radius:6px;background:transparent;color:#aab2bf;cursor:pointer;}' +
    '.vsz-gear:hover{background:#2f3541;color:#fff;}.vsz-gear.vsz-on{background:#2f3541;color:#3fb7e8;}.vsz-gear svg{display:block;width:18px;height:18px;}' +
    '.vsz-slider{-webkit-appearance:none;appearance:none;width:100%;height:20px;margin:0;background:transparent;cursor:pointer;}' +
    '.vsz-slider:focus{outline:none;}.vsz-slider:disabled{opacity:0.45;cursor:default;}' +
    '.vsz-slider::-webkit-slider-runnable-track{height:6px;border-radius:3px;' +
      'background:linear-gradient(to right,#3fb7e8 0%,#3fb7e8 var(--fill),#3a404c var(--fill),#3a404c 100%);}' +
    '.vsz-slider::-webkit-slider-thumb{-webkit-appearance:none;width:18px;height:18px;margin-top:-6px;border-radius:50%;' +
      'background:#fff;border:3px solid #3fb7e8;box-shadow:0 1px 4px rgba(0,0,0,0.5);}' +
    '.vsz-row{display:flex;align-items:center;gap:5px;}' +
    '.vsz-btn{flex:1;min-width:0;padding:5px 4px;font:inherit;font-size:12px;font-weight:600;color:#dfe3e9;background:#2a2f39;' +
      'border:1px solid #3d4451;border-radius:6px;cursor:pointer;}' +
    '.vsz-btn:hover{background:#363d4a;}.vsz-btn.vsz-on{color:#0b1420;background:#3fb7e8;border-color:#3fb7e8;}' +
    '.vsz-btn:disabled{opacity:0.45;cursor:default;}' +
    '.vsz-options{display:flex;flex-direction:column;gap:7px;padding-top:7px;border-top:1px solid rgba(255,255,255,0.1);font-size:12px;}' +
    '.vsz-label{flex:1;color:#ccd2db;}' +
    '.vsz-switch{flex:none;position:relative;width:34px;height:18px;padding:0;border:0;border-radius:9px;background:#454c5a;cursor:pointer;}' +
    '.vsz-switch::after{content:"";position:absolute;top:2px;left:2px;width:14px;height:14px;border-radius:50%;background:#fff;transition:left 0.12s;}' +
    '.vsz-switch.vsz-on{background:#3fb7e8;}.vsz-switch.vsz-on::after{left:18px;}' +
    '.vsz-status{display:flex;align-items:center;gap:6px;margin-top:auto;font-size:11px;color:#b4bbc7;min-height:14px;}' +
    '.vsz-dot{width:7px;height:7px;border-radius:50%;background:#5b6372;flex:none;}' +
    '.vsz-dot.vsz-live{background:#3fb7e8;box-shadow:0 0 6px #3fb7e8;}' +
    '@keyframes vsz-pulse{50%{opacity:0.25;}}.vsz-dot.vsz-busy{background:#3fb7e8;animation:vsz-pulse 0.8s infinite;}'

  var GEAR =
    '<button class="vsz-gear" ng-class="{\'vsz-on\': showOptions}" ng-click="showOptions = !showOptions" title="Options">' +
      '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round">' +
        '<path d="M4 7h9M19 7h1M4 17h1M11 17h9"></path><circle cx="16" cy="7" r="2.5"></circle><circle cx="8" cy="17" r="2.5"></circle></svg></button>'

  function option (label, model, action) {
    return '<div class="vsz-row"><span class="vsz-label">' + label + '</span>' +
      '<button class="vsz-switch" ng-class="{\'vsz-on\': ' + model + '}" ng-click="' + action + '"></button></div>'
  }

  var PRESETS = [0.5, 1, 2, 3, 5]

  function formatSize (v) {
    return String(Math.round(Number(v) * 100) / 100)
  }

  return {
    template:
      '<div class="bngApp vsz-root">' +
        '<style>' + STYLE + '</style>' +
        '<div class="vsz-head"><span class="vsz-title">Vehicle Size</span>' +
          '<span class="vsz-value" ng-class="{\'vsz-quiet\': isStock()}">{{ format(value) }}&times;</span>' + GEAR + '</div>' +
        '<input class="vsz-slider" type="range" min="{{ min }}" max="{{ max }}" step="0.05" ' +
          'ng-disabled="!canResize()" style="--fill: {{ fillPercent() }}%">' +
        '<div class="vsz-row">' +
          '<button class="vsz-btn" ng-repeat="p in presets" ng-disabled="!canResize()" ng-class="{\'vsz-on\': isPreset(p)}" ' +
            'ng-click="choose(p)">{{ format(p) + \'\u00d7\' }}</button>' +
        '</div>' +
        '<div class="vsz-options" ng-show="showOptions">' +
          '<div class="vsz-row"><span class="vsz-label">Weight</span>' +
            '<button class="vsz-btn" ng-class="{\'vsz-on\': weight !== \'heavy\'}" ng-click="setWeight(\'stock\')">Like stock</button>' +
            '<button class="vsz-btn" ng-class="{\'vsz-on\': weight === \'heavy\'}" ng-click="setWeight(\'heavy\')">With size</button></div>' +
          option('New vehicles too', 'keep', 'setKeep(!keep)') +
          '<button class="vsz-btn" ng-disabled="!canResize() || waiting > 0" ng-click="resizeAll()">Give every vehicle this size</button>' +
        '</div>' +
        '<div class="vsz-status"><span class="vsz-dot" ng-class="{\'vsz-busy\': busy || waiting > 0, \'vsz-live\': !isStock()}"></span>' +
          '<span>{{ statusText() }}</span></div>' +
      '</div>',
    replace: true,
    restrict: 'EA',
    scope: true,
    link: function (scope, element) {
      scope.min = 0.5
      scope.max = 5
      scope.value = 1
      scope.presets = PRESETS
      scope.busy = false
      scope.hasVehicle = true
      scope.reason = null
      scope.format = formatSize
      scope.showOptions = false
      scope.weight = 'stock'
      scope.keep = false
      scope.waiting = 0

      var slider = element[0].querySelector('.vsz-slider')
      var dragging = false
      var lastUserInput = 0
      var ECHO_IGNORE = 600 // ms: ignore the game's state for a moment after the user picks a size

      function lua (code) {
        if (window.bngApi && bngApi.engineLua) bngApi.engineLua(code)
      }

      // rebuilding a vehicle is heavy, so the size is only sent when the slider is released or a preset clicked
      function apply (value) {
        lastUserInput = Date.now()
        lua('local e = rawget(_G, "vehicleSize") if e then e.setSize(' + Number(value).toFixed(2) + ') end')
      }

      function setValue (value, fromSlider) {
        value = Math.min(scope.max, Math.max(scope.min, Math.round(Number(value) * 100) / 100))
        if (isNaN(value)) return
        scope.value = value
        if (!fromSlider) slider.value = String(value)
      }

      scope.isStock = function () { return Math.abs(scope.value - 1) < 0.01 }
      scope.canResize = function () { return scope.hasVehicle && !scope.reason && !scope.busy }
      scope.fillPercent = function () { return ((scope.value - scope.min) / (scope.max - scope.min)) * 100 }
      scope.isPreset = function (p) { return Math.abs(scope.value - p) < 0.01 }
      scope.choose = function (p) {
        setValue(p, false)
        apply(p)
      }

      function call (code) {
        lastUserInput = Date.now()
        lua('local e = rawget(_G, "vehicleSize") if e then e.' + code + ' end')
      }
      scope.setWeight = function (weight) { scope.weight = weight; call('setWeight("' + weight + '", 0)') }
      scope.setKeep = function (on) { scope.keep = on; call('setKeep(' + on + ', 0)') }
      scope.resizeAll = function () { call('resizeAll(0)') }

      scope.statusText = function () {
        if (!scope.hasVehicle) return 'No vehicle'
        if (scope.reason) return scope.reason
        if (scope.waiting > 0) return 'Resizing: ' + scope.waiting + ' more to go'
        if (scope.busy) return 'Rebuilding vehicle...'
        if (dragging) return 'Release to resize (rebuilds and repairs)'
        if (scope.isStock()) return 'Stock size'
        return formatSize(scope.value) + '\u00d7 size, ' + (scope.weight === 'heavy' ? formatSize(scope.value) + '\u00d7' : 'stock') + ' weight'
      }

      slider.addEventListener('input', function () {
        dragging = true
        var v = parseFloat(slider.value)
        scope.$evalAsync(function () { setValue(v, true) })
      })
      slider.addEventListener('change', function () {
        dragging = false
        var v = parseFloat(slider.value)
        scope.$evalAsync(function () {
          setValue(v, true)
          apply(scope.value)
        })
        // give the keyboard back to the game so the arrow keys keep driving
        slider.blur()
      })

      scope.$on('VehicleSizeState', function (event, data) {
        if (!data) return
        scope.$evalAsync(function () {
          if (typeof data.min === 'number') scope.min = data.min
          if (typeof data.max === 'number') scope.max = data.max
          scope.hasVehicle = data.hasVehicle !== false
          scope.busy = !!data.busy
          scope.reason = data.reason || null
          scope.waiting = Number(data.waiting) || 0
          if (!dragging && Date.now() - lastUserInput > ECHO_IGNORE) {
            setValue(data.size, false)
            scope.weight = data.weight || 'stock'
            scope.keep = !!data.keep
          }
        })
      })

      scope.$on('VehicleFocusChanged', function () {
        lua('local e = rawget(_G, "vehicleSize") if e then e.requestState() end')
      })

      slider.value = String(scope.value)
      // load the game-engine side if needed (normally the modScript already did) and ask for the current size
      lua('if not rawget(_G, "vehicleSize") then setExtensionUnloadMode("vehicleSize", "manual") extensions.load("vehicleSize") end ' +
          'local e = rawget(_G, "vehicleSize") if e then e.requestState() end')
    }
  }
}])
