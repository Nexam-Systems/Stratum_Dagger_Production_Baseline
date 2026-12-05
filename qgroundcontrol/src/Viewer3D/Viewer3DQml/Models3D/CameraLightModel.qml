import QtQuick
import QtQuick3D

Node {
    property real _pan: 0.001
    property real _tilt: 0.001
    property real _zoom: 1500
    property alias cameraOne: cameraPerspectiveOne
    property alias cameraOneRotation: cameraPerspectiveOne.eulerRotation
    property alias cameraTwoPosition: cameraPerspectiveTwo.position
    property real lightsBrightness: 0.3
    property real viewDistance: 50000

    function resetCamera() {
        // STRATUM KAN-55: assign vector components directly instead of constructing
        // Qt.vector3d(); the AOT-compiled Qt-singleton lookup in this document threw
        // "Qt was a singleton at compile time, but is not a singleton anymore" at
        // runtime, aborting the reset.
        camNode.position.x = 0;
        camNode.position.y = 0;
        camNode.position.z = 0;
        camNode.eulerRotation.x = 90;
        camNode.eulerRotation.y = 0;
        camNode.eulerRotation.z = 0;

        cameraPerspectiveTwo.position.x = _zoom * Math.sin(_tilt) * Math.cos(_pan);
        cameraPerspectiveTwo.position.y = _zoom * Math.cos(_tilt);
        cameraPerspectiveTwo.position.z = _zoom * Math.sin(_tilt) * Math.sin(_pan);
        cameraPerspectiveTwo.eulerRotation.x = 0;
        cameraPerspectiveTwo.eulerRotation.y = 0;
        cameraPerspectiveTwo.eulerRotation.z = 0;

        cameraPerspectiveOne.position.x = 0;
        cameraPerspectiveOne.position.y = 0;
        cameraPerspectiveOne.position.z = 0;
        cameraPerspectiveOne.eulerRotation.x = -90;
        cameraPerspectiveOne.eulerRotation.y = 0;
        cameraPerspectiveOne.eulerRotation.z = 0;
    }

    DirectionalLight {
        brightness: lightsBrightness
        eulerRotation.x: 180
    }

    // STRATUM KAN-55: shadow rendering disabled. Cascaded shadow maps with PCF16 soft
    // shadows crashed end-of-life GPU drivers (e.g. GeForce 920M, Kepler/R470 branch)
    // on scene load, and shadows add little to a terrain-map scene. The GCS hardware
    // GPU is not guaranteed, so the 3D scene stays conservative by default.
    DirectionalLight {
        brightness: 0.6
        castsShadow: false
        eulerRotation.x: 0
    }

    DirectionalLight {
        brightness: lightsBrightness
        eulerRotation.x: 90
    }

    DirectionalLight {
        brightness: lightsBrightness
        eulerRotation.x: 270
    }

    DirectionalLight {
        brightness: lightsBrightness
        eulerRotation.y: 90
    }

    DirectionalLight {
        brightness: lightsBrightness
        eulerRotation.y: -90
    }

    Node {
        id: camNode

        eulerRotation {
            x: 90
        }

        Node {
            id: cameraPerspectiveTwo

            position {
                x: _zoom * Math.sin(_tilt) * Math.cos(_pan)
                y: _zoom * Math.cos(_tilt)
                z: _zoom * Math.sin(_tilt) * Math.sin(_pan)
            }

            PerspectiveCamera {
                id: cameraPerspectiveOne

                clipFar: viewDistance
                clipNear: 25
                frustumCullingEnabled: true

                eulerRotation {
                    x: -90
                }
            }
        }
    }
}
