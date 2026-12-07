import SwiftUI
import Charts

#if os(iOS)
import UIKit
#endif

public extension View {
    /// Reads a touch in plot coordinates while leaving vertical scrolling to the screen.
    func chartTimeScrubbing(_ selection: Binding<Date?>, keepSelection: Bool = true) -> some View {
        chartOverlay { proxy in
            GeometryReader { geometry in
                if let anchor = proxy.plotFrame {
                    let plot = geometry[anchor]
                    ChartTouchSurface(
                        select: { x in
                            let x = min(max(0, x), plot.width)
                            selection.wrappedValue = proxy.value(atX: x, as: Date.self)
                        },
                        end: {
                            if !keepSelection { selection.wrappedValue = nil }
                        }
                    )
                    .frame(width: plot.width, height: plot.height)
                    .position(x: plot.midX, y: plot.midY)
                    .accessibilityHidden(true)
                }
            }
        }
    }
}

#if os(iOS)
private struct ChartTouchSurface: UIViewRepresentable {
    let select: (CGFloat) -> Void
    let end: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(surface: self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:)))
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.surface = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var surface: ChartTouchSurface

        init(surface: ChartTouchSurface) {
            self.surface = surface
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            otherGestureRecognizer.view is UIScrollView
        }

        @objc func tap(_ recognizer: UITapGestureRecognizer) {
            surface.select(recognizer.location(in: recognizer.view).x)
            surface.end()
        }

        @objc func pan(_ recognizer: UIPanGestureRecognizer) {
            switch recognizer.state {
            case .began, .changed:
                surface.select(recognizer.location(in: recognizer.view).x)
            case .ended, .cancelled, .failed:
                surface.end()
            default:
                break
            }
        }
    }
}
#else
private struct ChartTouchSurface: View {
    let select: (CGFloat) -> Void
    let end: () -> Void

    var body: some View {
        Color.clear.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { select($0.location.x) }
                .onEnded { _ in end() })
    }
}
#endif
