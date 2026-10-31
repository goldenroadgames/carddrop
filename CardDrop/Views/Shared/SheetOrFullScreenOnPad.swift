import SwiftUI

// A normal sheet on iPhone, full screen on iPad. The iPad form sheet is too
// short for the Sent Card and Inspire screens (see still_to_do.md, iPad).
// The presented view needs its own Close control: a full-screen cover can't
// be swiped away.
extension View {
    @ViewBuilder
    func sheetOrFullScreenOnPad<Content: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            fullScreenCover(isPresented: isPresented, content: content)
        } else {
            sheet(isPresented: isPresented, content: content)
        }
    }

    @ViewBuilder
    func sheetOrFullScreenOnPad<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            fullScreenCover(item: item, content: content)
        } else {
            sheet(item: item, content: content)
        }
    }
}
