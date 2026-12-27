import SwiftUI

/// Monochrome 576×136 safe area. The header gets the strongest weight; the
/// columns below it keep opposite directions and short metrics aligned.
struct ContextBoardView: View {
    let board: ContextBoard

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: board.title)
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .frame(height: 41)
            Rectangle().frame(height: 1).padding(.bottom, 4)
            ForEach(board.rows.indices, id: \.self) { index in
                let row = board.rows[index]
                HStack(spacing: 12) {
                    if !row.label.isEmpty {
                        Text(verbatim: row.label)
                            .font(.system(size: 21, weight: .semibold))
                            .frame(width: 94, alignment: .leading)
                    }
                    Text(verbatim: row.value)
                        .font(.system(size: 24, weight: .medium, design: .rounded))
                }
                .frame(height: 29)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .monospacedDigit()
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .frame(width: 576, height: 136, alignment: .topLeading)
        .background(.black)
    }
}
