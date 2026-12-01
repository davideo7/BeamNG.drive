angular.module('beamng.apps')
.directive('fillableTrunk', [function () {
  'use strict'

  var STYLE =
    '.ftk-root{box-sizing:border-box;width:100%;height:100%;padding:10px 12px;display:flex;flex-direction:column;gap:6px;' +
      'font-family:inherit;color:#f2f4f7;background:rgba(18,20,26,0.82);border-radius:6px;user-select:none;}' +
    '.ftk-head{display:flex;align-items:baseline;justify-content:space-between;}' +
    '.ftk-title{font-size:12px;letter-spacing:0.12em;text-transform:uppercase;color:#aab2bf;}' +
    '.ftk-value{font-size:20px;font-weight:700;line-height:1;font-variant-numeric:tabular-nums;color:#7bd88f;}' +
    '.ftk-value.ftk-empty{color:#d6dae1;}' +
    '.ftk-value.ftk-danger{color:#ff6b5b;}' +
    '.ftk-grid{display:grid;grid-template-columns:repeat(4,1fr);gap:4px;}' +
    '.ftk-mat{padding:4px 2px;font-size:11px;font-weight:600;line-height:1.15;color:#d6dae1;background:#2a2f39;' +
      'border:1px solid #3a404c;border-radius:4px;cursor:pointer;white-space:normal;}' +
    '.ftk-mat:hover{background:#353b47;}' +
    '.ftk-mat.ftk-on{color:#141414;background:#7bd88f;border-color:#7bd88f;}' +
    '.ftk-mat:disabled,.ftk-dump:disabled{opacity:0.5;cursor:default;}' +
    '.ftk-row{display:flex;align-items:center;gap:8px;}' +
    '.ftk-slider{-webkit-appearance:none;appearance:none;flex:1;height:22px;background:transparent;cursor:pointer;margin:0;}' +
    '.ftk-slider:focus{outline:none;}' +
    '.ftk-slider:disabled{opacity:0.5;cursor:default;}' +
    '.ftk-slider::-webkit-slider-runnable-track{height:6px;border-radius:3px;' +
      'background:linear-gradient(to right,#7bd88f 0%,#7bd88f var(--ftk-fill),#3a404c var(--ftk-fill),#3a404c 100%);}' +
    '.ftk-slider::-webkit-slider-thumb{-webkit-appearance:none;width:18px;height:18px;margin-top:-6px;border-radius:50%;' +
      'background:#fff;border:3px solid #7bd88f;box-shadow:0 1px 4px rgba(0,0,0,0.5);}' +
    '.ftk-dump{padding:4px 10px;font-size:12px;font-weight:600;color:#d6dae1;background:#2a2f39;border:1px solid #3a404c;' +
      'border-radius:4px;cursor:pointer;}' +
    '.ftk-dump:hover{background:#353b47;}' +
    '.ftk-status{display:flex;align-items:center;gap:6px;font-size:11px;color:#aab2bf;min-height:14px;margin-top:auto;}' +
    '.ftk-dot{width:7px;height:7px;border-radius:50%;background:#5b6372;flex:none;}' +
    '.ftk-dot.ftk-loaded{background:#7bd88f;box-shadow:0 0 6px #7bd88f;}' +
    '.ftk-dot.ftk-danger{background:#ff6b5b;box-shadow:0 0 6px #ff6b5b;}'

  var DEFAULT_MATERIALS = [
    {id: 'sand', name: 'Sand'}, {id: 'water', name: 'Water'}, {id: 'bowlingBalls', name: 'Bowling balls'},
    {id: 'rocks', name: 'Rocks'}, {id: 'wetConcrete', name: 'Wet concrete'}, {id: 'gunpowder', name: 'Gunpowder'},
    {id: 'packingPeanuts', name: 'Packing peanuts'}, {id: 'rubberDucks', name: 'Rubber ducks'},
    {id: 'iceCubes', name: 'Ice cubes'}, {id: 'orbeez', name: 'Orbeez'}, {id: 'bouncyBalls', name: 'Bouncy balls'}
  ]

  function formatMass (kg) {
    if (kg >= 995) return (kg / 1000).toFixed(1) + ' t'
    return Math.round(kg) + ' kg'
  }

  return {
    template:
      '<div class="bngApp ftk-root">' +
        '<style>' + STYLE + '</style>' +
        '<div class="ftk-head">' +
          '<span class="ftk-title">Fillable Trunk</span>' +
          '<span class="ftk-value" ng-class="{\'ftk-empty\': fill <= 0, \'ftk-danger\': material === \'gunpowder\' && fill > 0}">{{ massText() }}</span>' +
        '</div>' +
        '<div class="ftk-grid">' +
          '<button class="ftk-mat" ng-repeat="m in materials" ng-disabled="!canLoad()" ng-class="{\'ftk-on\': m.id === material}" ' +
            'ng-click="chooseMaterial(m.id)">{{ m.name }}</button>' +
        '</div>' +
        '<div class="ftk-row">' +
          '<input class="ftk-slider" type="range" min="0" max="100" step="5" ng-disabled="!canLoad()" ' +
            'style="--ftk-fill: {{ fill * 100 }}%">' +
          '<span style="width:38px;text-align:right;font-variant-numeric:tabular-nums">{{ (fill * 100) | number:0 }}%</span>' +
          '<button class="ftk-dump" ng-disabled="!canLoad() || fill <= 0" ng-click="dump()">Dump</button>' +
        '</div>' +
        '<div class="ftk-status">' +
          '<span class="ftk-dot" ng-class="{\'ftk-loaded\': fill > 0 && material !== \'gunpowder\', \'ftk-danger\': fill > 0 && material === \'gunpowder\'}"></span>' +
          '<span>{{ statusText() }}</span>' +
        '</div>' +
      '</div>',
    replace: true,
    restrict: 'EA',
    scope: true,
    link: function (scope, element) {
      scope.materials = DEFAULT_MATERIALS
      scope.material = 'sand'
      scope.fill = 0
      scope.mass = 0
      scope.volume = 0
      scope.source = ''
      scope.hasVehicle = true
      scope.reason = null

      var slider = element[0].querySelector('.ftk-slider')
      var dragging = false
      var lastUserInput = 0
      var sendTimer = null
      var pendingFill = null
      var lastSent = 0
      var SEND_INTERVAL = 80 // ms
      var ECHO_IGNORE = 400  // ms

      function lua (code) {
        if (window.bngApi && bngApi.engineLua) bngApi.engineLua(code)
      }

      function sendFillNow (fill) {
        lastSent = Date.now()
        lua('local e = rawget(_G, "fillableTrunk") if e then e.setFill(' + Number(fill).toFixed(2) + ') end')
      }

      // the weight changes smoothly in the car, so the fill can follow the slider while dragging
      function sendFill (fill) {
        lastUserInput = Date.now()
        pendingFill = fill
        var wait = SEND_INTERVAL - (Date.now() - lastSent)
        if (wait <= 0) {
          sendFillNow(pendingFill)
          pendingFill = null
        } else if (!sendTimer) {
          sendTimer = setTimeout(function () {
            sendTimer = null
            if (pendingFill !== null) { sendFillNow(pendingFill); pendingFill = null }
          }, wait)
        }
      }

      scope.canLoad = function () { return scope.hasVehicle && !scope.reason }

      scope.massText = function () {
        if (scope.fill <= 0) return 'Empty'
        return scope.mass > 0.5 ? formatMass(scope.mass) : Math.round(scope.fill * 100) + '%'
      }

      scope.statusText = function () {
        if (!scope.hasVehicle) return 'No vehicle'
        if (scope.reason) return scope.reason
        if (scope.material === 'gunpowder' && scope.fill > 0) return 'Gunpowder: a hard crash goes boom'
        var area = scope.source === 'estimated' ? 'Estimated cargo area' : 'Cargo area'
        if (scope.volume > 0) return area + ': about ' + Math.round(scope.volume * 1000) + ' L'
        return 'Pick a load and slide to fill'
      }

      scope.chooseMaterial = function (id) {
        scope.material = id
        lastUserInput = Date.now()
        lua('local e = rawget(_G, "fillableTrunk") if e then e.setMaterial("' + id + '") end')
      }

      scope.dump = function () {
        lua('local e = rawget(_G, "fillableTrunk") if e then e.dump() end')
      }

      slider.addEventListener('input', function () {
        dragging = true
        var v = parseFloat(slider.value) / 100
        scope.$evalAsync(function () { scope.fill = v })
        sendFill(v)
      })
      slider.addEventListener('change', function () {
        dragging = false
        sendFill(parseFloat(slider.value) / 100)
        slider.blur() // give the keyboard back to the game
      })

      scope.$on('FillableTrunkState', function (event, data) {
        if (!data) return
        scope.$evalAsync(function () {
          if (Array.isArray(data.materials) && data.materials.length) scope.materials = data.materials
          scope.hasVehicle = data.hasVehicle !== false
          scope.reason = data.reason || null
          scope.mass = Number(data.mass) || 0
          scope.volume = Number(data.volume) || 0
          scope.source = data.source || ''
          if (!dragging && pendingFill === null && Date.now() - lastUserInput > ECHO_IGNORE) {
            scope.material = data.material || scope.material
            scope.fill = Number(data.fill) || 0
            slider.value = String(Math.round(scope.fill * 100))
          }
        })
      })

      scope.$on('VehicleFocusChanged', function () {
        lua('local e = rawget(_G, "fillableTrunk") if e then e.requestState() end')
      })

      slider.value = '0'
      lua('if not rawget(_G, "fillableTrunk") then setExtensionUnloadMode("fillableTrunk", "manual") extensions.load("fillableTrunk") end ' +
          'local e = rawget(_G, "fillableTrunk") if e then e.requestState() end')

      scope.$on('$destroy', function () {
        if (sendTimer) clearTimeout(sendTimer)
        if (pendingFill !== null) sendFillNow(pendingFill)
      })
    }
  }
}])
