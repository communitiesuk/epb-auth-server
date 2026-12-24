describe "Acceptance: Documentation route" do
  context "when responding to request on /" do
    let(:response) { get "/" }

    it "returns status 200" do
      expect(response.status).to eq 200
    end

    it "returns json" do
      expect(response.content_type).to eq "application/json"
    end
  end
end
